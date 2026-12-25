#!/bin/bash
#
DIR="/home/ubuntu/fonts"
PRINTER="Pack Printer"

lpstat -p "$PRINTER" >/dev/null 2>&1 || { logger "chinese-fonts: printer not found"; exit 0; }

lp -d "$PRINTER" -o raw "$DIR/Msung.FNT"; sleep 5
lp -d "$PRINTER" -o raw "$DIR/Msung24BitMapGB2312.FNT"; sleep 5
lp -d "$PRINTER" -o raw "$DIR/GB.ZSU"; sleep 10
lp -d "$PRINTER" -o raw "$DIR/Test-UTF8.txt"

# Fast label printing
printf '! U1 setvar "media.speed" "6"\r\n' | lp -d "$PRINTER" -o raw -
sleep 2
printf '! U1 setvar "print.tone" "23"\r\n' | lp -d "$PRINTER" -o raw -

logger "chinese-fonts: fonts installed, speed set to 6"
