# hideksu for SC52DOMS1FZK7 (Docomo SC-52D): its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-e8abde9a-3.tar.gz
KEY=hideksu:e8abde9aafab90d6bed1a81006922289
INPUTS="SC52D/services.jar"
build() {
  tools/hideksupatch.sh "$IN/SC52D/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
