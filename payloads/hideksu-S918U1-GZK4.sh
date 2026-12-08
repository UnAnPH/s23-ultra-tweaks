# hideksu for S918U1UES8GZK4: its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-75c8485b-3.tar.gz
KEY=hideksu:75c8485bd538c7a38887a89d5ba73d9d
INPUTS="S918U1-GZK4/services.jar"
build() {
  tools/hideksupatch.sh "$IN/S918U1-GZK4/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
