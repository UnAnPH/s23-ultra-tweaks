# chargewatts for S918WVLU8GZIF: the patched SystemUI.apk's tail and one tail per AOD build it can run, the firmware's
# own and the Galaxy Store update (tools/chargewatts/build.sh; the phone rebuilds each from its stock APK)
PAYLOAD=chargewatts-S918WVLU8GZIF-5.tar.gz
KEY=chargewatts:adcea3e330bb75ab20c8a3602d5a3a65
INPUTS="S918W/SystemUI.apk S918W/AODService_v80.apk store/AODService-8.9.67.3.apk"
build() {
  tools/chargewatts/build.sh systemui "$IN/S918W/SystemUI.apk" "$W/sysui"
  cp "$W/sysui/SystemUI.tail" "$OUT/"
  for a in S918W/AODService_v80.apk store/AODService-8.9.67.3.apk; do
    rm -rf "$W/aod"; tools/chargewatts/build.sh aod "$IN/$a" "$W/aod"
    cp "$W"/aod/AOD-*.tail "$OUT/"   # build.sh names it by the patched APK's md5
  done
}
