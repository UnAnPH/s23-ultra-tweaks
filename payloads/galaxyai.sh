# galaxyai: the S24's (S928BXXS6EZK1) Call Assist, Now Brief (Smart Suggestions) and Creative Studio (SketchBook)
PAYLOAD=galaxyai-S918WVLU8GZIF-2.tar.gz
INPUTS="S928B/CallAssistant.apk S928B/SamsungSmartSuggestions.apk S928B/SketchBook.apk"
build() { for n in $INPUTS; do put "$n" "${n#*/}"; done; }
