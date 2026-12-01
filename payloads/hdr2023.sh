# hdr2023: the 2023 S23 firmware's (S918WVLS2BWKA) bracket and hybrid HDR libraries and their wrappers
PAYLOAD=hdr2023-S918WVLU8GZIF.tar.gz
INPUTS="S918W-BWKA/libAEBHDR_wrapper.camera.samsung.so S918W-BWKA/libae_bracket_hdr.arcsoft.so
  S918W-BWKA/libhybridHDR_wrapper.camera.samsung.so S918W-BWKA/libhybrid_high_dynamic_range.arcsoft.so"
build() { for n in $INPUTS; do put "$n" "${n#*/}"; done; }
