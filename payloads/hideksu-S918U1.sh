# hideksu for S918U1UEU8GZIF: its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-c438dd27-3.tar.gz
KEY=hideksu:c438dd27a76486855d01e74379e13b5d
INPUTS="S918U1/services.jar"
build() {
  tools/hideksupatch.sh "$IN/S918U1/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
