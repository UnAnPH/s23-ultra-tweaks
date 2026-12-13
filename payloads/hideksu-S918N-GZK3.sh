# hideksu for S918NKSS8GZK3 (SM-S918N): its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-c1384c86-3.tar.gz
KEY=hideksu:c1384c86ca46dd1e9d946b56f23e74b4
INPUTS="S918N-GZK3/services.jar"
build() {
  tools/hideksupatch.sh "$IN/S918N-GZK3/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
