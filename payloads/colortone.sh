# colortone: the S24's (S928BXXS6EZK1) colour-tone service, com.samsung.android.sead, and its permissions
PAYLOAD=colortone-S918WVLU8GZIF-2.tar.gz
INPUTS="S928B/EnvironmentAdaptiveDisplay.apk S928B/privapp-permissions-com.samsung.android.sead.xml"
build() { for n in $INPUTS; do put "$n" "${n#*/}"; done; }
