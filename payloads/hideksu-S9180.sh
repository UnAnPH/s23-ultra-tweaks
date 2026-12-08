# hideksu for S9180ZHS8GZK4 (SM-S9180): its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-5555d2bd-3.tar.gz
KEY=hideksu:5555d2bd3636300e066c91298d9b391d
INPUTS="S9180/services.jar"
build() {
  tools/hideksupatch.sh "$IN/S9180/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
