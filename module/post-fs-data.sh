# s23-ultra-tweaks: KernelSU post-fs-data script, for uiprotect only. KernelSU runs it before zygote starts and waits
# for it, so it does as little as it can and returns at once. It turns on the cgroup v2 memory controller for the
# root, system and apps groups before system_server and the apps start, so their memory is charged to their own
# groups from the first page (turned on later, what they already use stays charged to the root group, where the
# memory.low that tweaks.sh sets can't protect it).
# All it changes is three cgroup.subtree_control files, which live in the kernel's memory: nothing on any partition, no
# property, no mount. A boot without it (uiprotect un-picked, or "Turn features back on after a restart" off) is stock.
# It does nothing unless uiprotect is among the saved picks and the boot apply is on, and not when the last automatic
# apply didn't finish (boot.pending / boot.skip, tweaks.sh's own fail-safe).
# Its own fail-safe: it leaves uiprotect.bootcheck before it changes anything, and tweaks.sh boot deletes it once
# sys.boot_completed is 1. Still there at the next boot means a boot after an early enable never completed: it isn't
# done again (uiprotect.noearly) until uiprotect is applied from the module page. The boot apply then turns the
# controller on itself, after the boot, with a framework restart.
# Only the shell's own commands and plain file writes: KernelSU runs this in BusyBox's standalone mode.
V=/data/adb/s23tweaks; C=/sys/fs/cgroup; MARK=/dev/s23tweaks_uiprotect_early

has() { s=""; read -r s 2>/dev/null < $1/cgroup.subtree_control; case " $s " in *" memory "*) return 0 ;; esac; return 1; }
on() {   # GROUP: 0 once it hands the memory controller to its children
  has $1 && return 0
  if [ $1 != $C ]; then   # cgroup v2: a group with processes of its own can't
    p=""; read -r p 2>/dev/null < $1/cgroup.procs; [ -z "$p" ] || return 1
  fi
  { echo +memory > $1/cgroup.subtree_control; } 2>/dev/null
  has $1
}

# The groups Android hadn't made yet when this ran: wait for them, 0.1 s at a time, for up to 5 minutes
if [ "$1" = wait ]; then
  done=$2; t=0
  while [ $t -lt 3000 ]; do
    left=0
    for g in system apps; do
      case " $done " in *" $g "*) continue ;; esac
      if [ -d $C/$g ] && on $C/$g; then done="$done $g"; echo "$done ($g $((t / 10)).$((t % 10)) s after post-fs-data)" > $MARK
      else left=1; fi
    done
    [ $left = 0 ] && exit 0
    sleep 0.1; t=$((t + 1))
  done
  exit 0
fi

[ -f $V/autostart ] || exit 0
picks=""; read -r picks 2>/dev/null < $V/choices
case " $picks " in *" uiprotect "*) ;; *) exit 0 ;; esac
{ [ -e $V/boot.pending ] || [ -e $V/boot.skip ] || [ -e $V/uiprotect.noearly ]; } && exit 0
if [ -e $V/uiprotect.bootcheck ]; then
  rm -f $V/uiprotect.bootcheck
  echo "the boot after an early enable didn't complete" > $V/uiprotect.noearly
  exit 0
fi
ctl=""; read -r ctl 2>/dev/null < $C/cgroup.controllers
case " $ctl " in *" memory "*) ;; *) exit 0 ;; esac

echo $$ > $V/uiprotect.bootcheck; sync
on $C || exit 0
done=root
for g in system apps; do [ -d $C/$g ] && on $C/$g && done="$done $g"; done
echo "$done at post-fs-data" > $MARK
case " $done " in *" system "*" apps "*) exit 0 ;; esac
setsid sh "$0" wait "$done" </dev/null >/dev/null 2>&1 &
exit 0
