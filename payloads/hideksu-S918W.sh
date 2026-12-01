# hideksu for S918WVLU8GZIF: its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-S918WVLU8GZIF-3.tar.gz
KEY=hideksu:30d17f5d60b0d42585b97a94412f6e12
INPUTS="S918W/services.jar"
build() {
  tools/hideksupatch.sh "$IN/S918W/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
