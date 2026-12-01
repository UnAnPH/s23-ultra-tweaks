# audioeraser: the S24's (S928BXXS6EZK1) sound source separation libraries, models and public-library list
PAYLOAD=audioeraser-S918WVLU8GZIF.tar.gz
INPUTS="S928B/fastScanner.tflite S928B/mss_v0.23.0_VMWO_2_fp32.sorione S928B/public.libraries-audio.samsung.txt
  S928B/libmultisourceseparator.audio.samsung.so S928B/libmultisourceseparator.so S928B/libsbs.so
  S928B/libtensorflowlite_gpu_delegate.so S928B/libveframework.videoeditor.samsung.so"
build() { for n in $INPUTS; do put "$n" "${n#*/}"; done; }
