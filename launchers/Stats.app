#!/bin/sh
# PocKoBook: "Stats", the reading statistics as an app of their own
# (pockobook.koplugin/statsapp.lua). Goes in applications/ on the reader: the firmware lists
# it among the applications by its file's name, and from there it goes in the home screen's
# dock. Run by KOReader's luajit from KOReader's folder, as koreader.app runs KOReader; what
# it prints goes to statistiche.log there, kept to its last 200 KB.

# As koreader.app: firmware 6.11 rejects executable-stack libraries otherwise
export GLIBC_TUNABLES="${GLIBC_TUNABLES}${GLIBC_TUNABLES:+:}glibc.rtld.execstack=2"
export LC_ALL="en_US.UTF-8"

KOREADER_DIR='/mnt/ext1/applications/koreader'
export LD_LIBRARY_PATH="${KOREADER_DIR}/libs${LD_LIBRARY_PATH+:}${LD_LIBRARY_PATH}"
cd "${KOREADER_DIR}" || exit

LOG='statistiche.log'
if [ -e "${LOG}" ]; then
    tail -c 200000 "${LOG}" >"${LOG}.new"
    mv -f "${LOG}.new" "${LOG}"
fi
exec ./luajit plugins/pockobook.koplugin/statsapp.lua >>"${LOG}" 2>&1
