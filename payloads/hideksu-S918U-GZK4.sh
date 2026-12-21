# hideksu for S918USQS8GZK4: its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-pending-3.tar.gz
KEY=hideksu:pending
INPUTS="S918U-GZK4/services.jar"
build() {
  tools/hideksupatch.sh "$IN/S918U-GZK4/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
