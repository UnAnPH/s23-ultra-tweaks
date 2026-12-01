# camerahdr: the multi-frame and low-light HDR libraries of the 2023 S23 firmware (One UI 6, S918WVLS2BWKA)
PAYLOAD=camerahdr-S918WVLU8GZIF.tar.gz
INPUTS="S918W-BWKA/libhigh_dynamic_range.arcsoft.so S918W-BWKA/liblow_light_hdr.arcsoft.so"
build() { for n in $INPUTS; do put "$n" "${n#*/}"; done; }
