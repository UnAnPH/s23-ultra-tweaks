"""Host checks for the aptX HD profiles and the S918U1 patch."""

import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class AptxHdTests(unittest.TestCase):
    def shell(self, body, *args):
        script = (ROOT / "device/tweaks.sh").read_text()
        block = script.split("# aptX HD (experimental):", 1)[1].split("# Super steady's", 1)[0]
        result = subprocess.run(
            ["sh", "-c", "# aptX HD (experimental):" + block + "\n" + body, "test", *map(str, args)],
            text=True, capture_output=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def test_profiles_keep_b_and_select_u1_with_priority(self):
        result = self.shell("""
            rmodel=SM-S918B build=S918BXXSAGZK4
            ax_profile
            echo "$AX_PATCH $AX_STOCK_HASH $AX_PRIORITY"
            rmodel=SM-S918U1 build=S918U1UEU8GZIF
            ax_profile
            echo "$AX_PATCH $AX_STOCK_HASH $AX_PRIORITY"
            build=S918U1UEU8UNKNOWN
            ! ax_profile
        """)
        self.assertEqual(result.splitlines(), [
            "libbluetooth_jni-aptxhd-S918BXXSAGZK4.patch c4064afd6508ad8e73b966e4f5c380b2 -",
            "libbluetooth_jni-aptxhd-S918U1UEU8GZIF.patch "
            "2d68e5b0baeed136073836d0f241957fa10280f73990319090ec6e33d841af2c 4001",
        ])

    @unittest.skipUnless(os.getenv("S23T_APTXHD_U1_STOCK"), "local stock ELF not supplied")
    def test_patch_matches_the_u1_elf_tested_with_bti031(self):
        stock = Path(os.environ["S23T_APTXHD_U1_STOCK"])
        with tempfile.TemporaryDirectory() as tmp:
            patched = Path(tmp) / "patched.so"
            self.shell("""
                D=$1
                md5() { md5sum "$1" | cut -d' ' -f1; }
                rmodel=SM-S918U1 build=S918U1UEU8GZIF
                ax_profile && ax_patch_copy "$2" "$3"
            """, ROOT / "device", stock, patched)
            self.assertEqual(hashlib.sha256(patched.read_bytes()).hexdigest(),
                             "8a8adb9e60e2506b4a7a5c88a9d1d5d899625ecdaa352b2133bf4d1320a1b943")

    def test_u1_refuses_an_unknown_input_before_copying_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "unknown.so"
            source.write_bytes(b"a different firmware")
            patched = Path(tmp) / "patched.so"
            self.shell("""
                D=$1
                rmodel=SM-S918U1 build=S918U1UEU8GZIF
                ax_profile && ! ax_patch_copy "$2" "$3"
            """, ROOT / "device", source, patched)
            self.assertFalse(patched.exists())

    def test_u1_runtime_property_rollback_distinguishes_absent_and_empty(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = self.shell("""
                AX_RUNTIME=$1
                AX_RP=test_resetprop
                owe() { :; }
                getprop() {
                    if [ "$#" = 1 ]; then
                        [ "$1" != "$AX_PRI" ] || printf '%s\\n' "$priority"
                    else
                        [ "$priority_present" = no ] || printf '[%s]: [%s]\\n' "$AX_PRI" "$priority"
                        printf '[%s]: [%s]\\n' "$AX_PROP" "$cap"
                    fi
                }
                test_resetprop() {
                    [ "$1" = -n ] || return 1
                    case "$2" in
                        --delete) [ "$3" = "$AX_PRI" ] || return 1; priority_present=no; priority= ;;
                        "$AX_PRI") priority_present=yes; priority=$3 ;;
                        "$AX_PROP") cap=$3 ;;
                        *) return 1 ;;
                    esac
                }
                priority_present=no priority= cap=
                ax_runtime_set "$AX_PRI" 4001 "$AX_RUNTIME/priority" &&
                    ax_runtime_set "$AX_PROP" "$AX_U1_CAP" "$AX_RUNTIME/offload" &&
                    ax_runtime_off || exit 1
                echo "$priority_present:$priority:$cap"
            """, tmp)
            self.assertEqual(result, "no::\n")

    def test_off_leaves_another_modules_mount_alone(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = self.shell("""
                AX_RUNTIME=$1 AX_UNDO=$1/persistent
                ax_target() { echo /apex/other/libbluetooth_jni.so; }
                bound() { return 0; }
                ax_same_file() { return 1; }
                umount() { echo 'touched foreign mount'; return 1; }
                ax_init_namespace() { return 0; }
                aptxhd_off
            """, tmp)
            self.assertEqual(result, "")

    def test_apply_refuses_a_private_namespace(self):
        result = self.shell("""
            aptxhd_why() { :; }
            ax_profile() { return 0; }
            ax_init_namespace() { return 1; }
            ax_target() { echo 'unexpected: mount target inspected'; }
            log() { echo "$*"; }
            ! aptxhd_apply
        """)
        self.assertEqual(result, "aptxhd: apply needs init's mount namespace\n")

    def test_cleanup_continues_and_saves_unrestored_legacy_caps(self):
        script = (ROOT / "device/tweaks.sh").read_text()
        start = script.index("  ax_runtime_off ||", script.index("  if dual5g_restore; then"))
        cleanup = script[start:script.index("  nh_off &&", start)]
        delete = script.split("  rm -f /data/adb/service.d/s23tweaks.sh\n", 1)[1].split('  say "done;', 1)[0]
        for failure in ("runtime", "persistent", "both", "collision", "empty"):
            with self.subTest(failure=failure), tempfile.TemporaryDirectory() as tmp:
                state = Path(tmp) / "state"
                state.mkdir()
                backup = state / "undo"
                original = "" if failure == "empty" else "sbc-aptx-ssc-hifi"
                backup.write_text(original + "\n")
                saved = Path(tmp) / "state.aptxhd_cap"
                if failure == "collision":
                    saved.write_text("older\n")
                output = self.shell("""
                    V=$1 AX_UNDO=$1/undo failure=$2
                    cap=${3:+$3-}aptx_hd
                    say() { echo "$*"; }
                    getprop() { echo "$cap"; }
                    setprop() { [ "$failure" = runtime ] && cap=$2; }
                    ax_runtime_off() { [ "$failure" = persistent ]; }
                """ + cleanup + '\necho continued\n' + delete + '\n:', state, failure, original)
                self.assertIn("continued", output)
                self.assertEqual(state.exists(), failure == "collision")
                if failure == "runtime":
                    self.assertFalse(saved.exists())
                    self.assertNotIn("setprop ", output)
                    continue
                retained = backup if failure == "collision" else saved
                self.assertEqual(retained.read_text(), original + "\n")
                self.assertIn(str(retained), output)
                self.assertIn(f"setprop persist.bluetooth.samsung.a2dp_offload.cap '{original}'", output)
                if failure == "collision":
                    self.assertEqual(saved.read_text(), "older\n")

    def test_legacy_restore_does_not_overwrite_an_external_change(self):
        with tempfile.TemporaryDirectory() as tmp:
            backup = Path(tmp) / "undo"
            backup.write_text("original\n")
            self.shell("""
                AX_UNDO=$1
                getprop() { echo external; }
                setprop() { exit 2; }
                ! ax_cap_off
            """, backup)
            self.assertTrue(backup.exists())

    def apply_profile(self, failure="none", model="B"):
        with tempfile.TemporaryDirectory() as tmp:
            output = self.shell("""
                V=$1 AX_UNDO=$1/undo/aptxhd_cap
                AX_IMAGE=$1/copy.so AX_RUNTIME=$1/runtime AX_MOUNTINFO=$1/mountinfo
                AX_BB=busybox AX_RP=resetprop
                failure=$2 rmodel=SM-S918B build=S918BXXSAGZK4
                if [ "$3" = U1 ]; then rmodel=SM-S918U1 build=S918U1UEU8GZIF; fi
                cap=$AX_BASE_CAP mounted=0
                if [ "$failure" = legacy ]; then
                    mkdir "$V/undo" && echo "$cap" > "$AX_UNDO" || exit 1
                    cap=$cap-aptx_hd
                fi
                ax_init_namespace() { return 0; }
                aptxhd_why() { :; }
                ax_target() { echo /stock.so; }
                ax_owned() { [ "$mounted" = 1 ]; }
                bound() { ax_owned "$1"; }
                ax_file_hash() { echo "$AX_PATCHED_HASH"; }
                chmod() { :; }
                chown() { [ "$*" = "0:0 $AX_IMAGE" ]; }
                ls() {
                    [ "$*" = "-Z /stock.so" ] && [ "$failure" != stock_label ] || return 1
                    echo 'u:object_r:system_lib_file:s0 /stock.so'
                }
                set_meta() {
                    [ "$1" = "$AX_IMAGE" ] && [ "$2" = 644 ] && [ "$3" = u:object_r:system_lib_file:s0 ] || return 1
                    echo 'label the copy'
                    [ "$failure" != copy_label ]
                }
                chcon() { return 1; }  # Toybox rejects --reference.
                mount() {
                    echo 'bind the copy'
                    [ "$failure" != mount ] && mounted=1
                }
                busybox() {
                    case "$4" in
                        bind) mount ;;
                        remount,bind,ro)
                            echo remount
                            [ "$failure" != remount ] || return 1
                            mode=ro
                            [ "$failure" != writable ] || mode=rw
                            echo "1 2 0:1 /copy /stock.so $mode,nosuid - ext4 /dev/test rw" > "$AX_MOUNTINFO" ;;
                        *) return 1 ;;
                    esac
                }
                umount() { echo unmount; mounted=0; }
                getprop() {
                    if [ "$#" = 0 ]; then
                        echo "[$AX_PROP]: [$cap]"
                        [ -z "$priority" ] || echo "[$AX_PRI]: [$priority]"
                    elif [ "$1" = "$AX_PROP" ]; then echo "$cap"; fi
                }
                resetprop() {
                    [ "$1" = -n ] || return 1
                    case "$2" in
                        "$AX_PROP") echo volatile; cap=$3 ;;
                        "$AX_PRI") echo "priority=$3"; priority=$3 ;;
                        --delete) echo delete; priority= ;;
                        *) return 1 ;;
                    esac
                }
                setprop() { echo 'write the property'; cap=$2; }
                owe() { :; }
                log() { :; }
                dumpsys() { :; }
                aptxhd_apply; echo "rc=$? cap=$cap"
                if [ "$failure" = cleanup ]; then
                    unset rmodel
                    ax_runtime_off || exit 1
                    echo "restored=$cap"
                elif [ "$failure" = repeat ]; then
                    aptxhd_apply && aptxhd_off || exit 1
                    echo "restored=$cap"
                fi
            """, tmp, failure, model)
            return output.splitlines(), (Path(tmp) / "undo/aptxhd_cap").exists()

    def test_b_labels_and_mounts_before_enabling_offload(self):
        self.assertEqual(self.apply_profile(), ([
            "label the copy", "bind the copy", "remount", "volatile", "rc=0 cap=sbc-aptx-ssc-hifi-aptx_hd",
        ], False))

    def test_migrate_legacy_before_runtime_override(self):
        self.assertEqual(self.apply_profile("legacy"), ([
            "label the copy", "bind the copy", "remount", "write the property",
            "volatile", "rc=0 cap=sbc-aptx-ssc-hifi-aptx_hd",
        ], False))

    def test_repeat_and_unpick(self):
        for model, cap in (("B", "sbc-aptx-ssc-hifi-aptx_hd"), ("U1", "sbc-aptx-aptx_hd-ssc-hifi")):
            with self.subTest(model=model):
                before = ["priority=4001"] if model == "U1" else []
                after = ["delete"] if model == "U1" else []
                self.assertEqual(self.apply_profile("repeat", model), ([
                    "label the copy", "bind the copy", "remount", *before, "volatile",
                    f"rc=0 cap={cap}", "unmount", *after, "volatile", "restored=sbc-aptx-ssc-hifi",
                ], False))

    def test_bad_remount_never_enables_caps(self):
        for mode in ("remount", "writable"):
            with self.subTest(mode=mode):
                self.assertEqual(self.apply_profile(mode), ([
                    "label the copy", "bind the copy", "remount", "unmount", "rc=1 cap=sbc-aptx-ssc-hifi",
                ], False))

    def test_b_uninstall_without_phone_facts(self):
        operations, _ = self.apply_profile("cleanup")
        self.assertEqual(operations[-1], "restored=sbc-aptx-ssc-hifi")

    def test_w_and_unknown_b_list_are_unavailable(self):
        result = self.shell("""
            D=$1 AX_RP=/bin/sh AX_BB=/bin/sh
            rmodel=SM-S918W build=S918WVLU8GZIF
            ax_init_namespace() { :; }
            log() { echo "$*"; }
            getprop() { echo external; }
            ax_target() { exit 2; }
            ! aptxhd_apply || exit 1
            rmodel=SM-S918B build=S918BXXSAGZK4
            aptxhd_why
        """, ROOT / "device")
        self.assertIn("no aptX HD patch", result)
        self.assertIn("offload codec list", result)

    def test_b_refuses_to_mount_when_label_is_missing_or_cannot_be_set(self):
        for failure, operations in (("stock_label", []), ("copy_label", ["label the copy"])):
            with self.subTest(failure=failure):
                self.assertEqual(self.apply_profile(failure), (operations + ["rc=1 cap=sbc-aptx-ssc-hifi"], False))

    def test_b_leaves_offload_property_and_undo_untouched_when_mount_fails(self):
        self.assertEqual(self.apply_profile("mount"), ([
            "label the copy", "bind the copy", "rc=1 cap=sbc-aptx-ssc-hifi",
        ], False))

    def test_u1_rolls_back_only_when_stock_is_confirmed_loaded(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = self.shell("""
                AX_RUNTIME=$1
                ax_profile() { AX_PRIORITY=4001; AX_STOCK_HASH=stock; }
                ax_init_namespace() { return 0; }
                ax_owned() { return 0; }
                ax_target() { echo /path; }
                aptxhd_is_on() { return 1; }
                ax_bt_pid() { echo 12; }
                ax_bt_mapped() { return "$mapping_missing"; }
                ax_file_hash() { echo stock; }
                aptxhd_off() { echo rollback; return "$rollback_rc"; }
                log() { echo "$*"; }
                mapping_missing=1
                aptxhd_check_u1
                mapping_missing=0 rollback_rc=0
                aptxhd_check_u1
                rollback_rc=1
                aptxhd_check_u1
            """, tmp)
            self.assertEqual(result.splitlines(), [
                "aptxhd: Bluetooth mapping pending; verify when Bluetooth is on",
                "aptxhd: Bluetooth still mapped stock after restart; rolling back the U1 profile",
                "rollback",
                "aptxhd: rollback complete; turn Bluetooth off and on to reload the restored codec properties",
                "aptxhd: Bluetooth still mapped stock after restart; rolling back the U1 profile",
                "rollback",
                "aptxhd: rollback incomplete; reboot with aptX HD unpicked",
            ])
            self.assertTrue((Path(tmp) / "bind-failed").is_file())


if __name__ == "__main__":
    unittest.main()
