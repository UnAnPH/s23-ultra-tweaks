# hideksu for S918WVLS8GZK4: its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-85308b82-3.tar.gz
KEY=hideksu:85308b827e10fa588d273db14f40a0d4
INPUTS="S918W-GZK4/services.jar"
build() {
  tools/hideksupatch.sh "$IN/S918W-GZK4/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
