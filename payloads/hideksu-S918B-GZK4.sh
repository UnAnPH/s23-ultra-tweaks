# hideksu for S918BXXSAGZK4: its stock services.jar with src/hideksu/H.smali hooked in (tools/hideksupatch.sh)
PAYLOAD=hideksu-80e4e864-3.tar.gz
KEY=hideksu:80e4e864af2fb04dc0290a00d639821d
INPUTS="S918B-GZK4/services.jar"
build() {
  tools/hideksupatch.sh "$IN/S918B-GZK4/services.jar" "$W/hk"
  tar -xzf "$W"/hk/hideksu-*.tar.gz -C "$OUT"
}
