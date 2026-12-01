# hideksu for S918BXXUAGZIF: its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-7dc62286-3.tar.gz
KEY=hideksu:7dc62286f9f0675f84459943cdc397b6
INPUTS="S918B/services.jar"
build() {
  tools/hideksupatch.sh "$IN/S918B/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
