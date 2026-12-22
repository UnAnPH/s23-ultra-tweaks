# hideksu for S918USQS8GZK4: its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-76a2aac4-3.tar.gz
KEY=hideksu:76a2aac498d87278539f9b4eeb90bba0
INPUTS="S918U-GZK4/services.jar"
build() {
  tools/hideksupatch.sh "$IN/S918U-GZK4/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
