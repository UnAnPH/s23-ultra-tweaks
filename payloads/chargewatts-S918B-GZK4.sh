# chargewatts for S918BXXSAGZK4: the patched SystemUI.apk's tail and one tail per AOD build it can run, the firmware's
# own and the Galaxy Store update (tools/chargewatts/build.sh; the phone rebuilds each from its stock APK)
PAYLOAD=chargewatts-S918BXXSAGZK4.tar.gz
KEY=chargewatts:91aa54cbf49180ff57763abd70ea01ce
INPUTS="S918B-GZK4/SystemUI.apk S918B-GZK4/AODService_v80.apk store/AODService-8.9.67.3.apk"
build() {
  tools/chargewatts/build.sh systemui "$IN/S918B-GZK4/SystemUI.apk" "$W/sysui"
  cp "$W/sysui/SystemUI.tail" "$OUT/"
  for a in S918B-GZK4/AODService_v80.apk store/AODService-8.9.67.3.apk; do
    rm -rf "$W/aod"; tools/chargewatts/build.sh aod "$IN/$a" "$W/aod"
    cp "$W"/aod/AOD-*.tail "$OUT/"   # build.sh names it by the patched APK's md5
  done
}
