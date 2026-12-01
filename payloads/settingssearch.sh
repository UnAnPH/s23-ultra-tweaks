# settingssearch: the S24's (S928BXXS6EZK1) Settings search app, com.android.settings.intelligence
PAYLOAD=settingssearch-S918WVLU8GZIF-2.tar.gz
INPUTS="S928B/SecSettingsIntelligence.apk"
build() { for n in $INPUTS; do put "$n" "${n#*/}"; done; }
