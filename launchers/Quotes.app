#!/bin/sh
# PocKoBook: "Quotes", KOReader's highlights and notes of every book as an app of their own
# (pockobook.koplugin/quotesapp.lua). Goes in applications/ on the reader: the firmware lists
# it among the applications by its file's name, and from there it goes in the home screen's
# dock. Run by KOReader's luajit from KOReader's folder, as koreader.app runs KOReader; what
# it prints goes to quotes.log there, kept to its last 200 KB.

# As koreader.app: firmware 6.11 rejects executable-stack libraries otherwise
export GLIBC_TUNABLES="${GLIBC_TUNABLES}${GLIBC_TUNABLES:+:}glibc.rtld.execstack=2"
export LC_ALL="en_US.UTF-8"

KOREADER_DIR='/mnt/ext1/applications/koreader'
export LD_LIBRARY_PATH="${KOREADER_DIR}/libs${LD_LIBRARY_PATH+:}${LD_LIBRARY_PATH}"
cd "${KOREADER_DIR}" || exit

# As koreader.app: KOReader's dictionary module then names the dictionaries data/dict/...,
# as its settings do (their order, the ones switched off). Without it they are ./data/dict/...
# here, none is found in the settings, and the results come in the names' alphabetical order.
export STARDICT_DATA_DIR="data/dict"

LOG='quotes.log'
if [ -e "${LOG}" ]; then
    tail -c 200000 "${LOG}" >"${LOG}.new"
    mv -f "${LOG}.new" "${LOG}"
fi
exec ./luajit plugins/pockobook.koplugin/quotesapp.lua >>"${LOG}" 2>&1
