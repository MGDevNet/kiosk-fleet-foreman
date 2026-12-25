#!/bin/bash
# change-speed.sh — set Pack Printer to the Example Co standard: speed 6 (ZD421 203 dpi max) + darkness 23
# Same values as change-printer.sh and install-chinese-fonts.sh. Prints a config label at the end.
PRINTER="Pack Printer"

printf '! U1 setvar "media.speed" "6"\r\n' | lp -d "$PRINTER" -o raw -
sleep 2
printf '! U1 setvar "print.tone" "23"\r\n' | lp -d "$PRINTER" -o raw -
sleep 2

# Print config label to verify (should show PRINT SPEED 6.0)
printf '~WC' | lp -d "$PRINTER" -o raw -
echo "Done — verify config label shows speed 6"