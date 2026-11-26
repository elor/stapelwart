#!/bin/bash
# Paritätstest: dieselben Szenarien durch yabai-columns (Trockenlauf, Referenz) und
# stapelwart --simulate; Befehle (sortiert) und Zustand müssen übereinstimmen.
# Fenster/Apps sind erfunden. Aufruf: scripts/parity.sh [pfad/zu/stapelwart]
set -u
REF=${REF:-$HOME/.local/bin/yabai-columns}
SW=${1:-$(cd "$(dirname "$0")/.." && pwd)/.build/debug/stapelwart}
if [ ! -x "$REF" ]; then echo "parity: übersprungen (Referenz $REF fehlt)"; exit 0; fi
T=$(mktemp -d "${TMPDIR:-/tmp}/stapelwart-parity.XXXX"); trap 'rm -rf "$T"' EXIT
A=$T/a; B=$T/b; mkdir -p "$A" "$B"
export YC_BI=BUILTIN
pass=0; fail=0; nonempty=0; skipped=0
# bewusst geänderte Fälle (Stapelwart weicht absichtlich von yabai-columns ab; im selftest abgedeckt)
ABSICHT="|Space Mitte umschalten|left schon drin|Laptopfenster→extern:q1|Laptopfenster→extern:q2|Laptopfenster→extern:q3|Laptopfenster→extern:q4|nur Laptop:q1|"

disp_std='[{"index":1,"uuid":"BUILTIN","has-focus":true,"frame":{"x":0,"y":0,"w":1710,"h":1112}},
 {"index":2,"uuid":"EXT","has-focus":false,"frame":{"x":1710,"y":0,"w":2560,"h":1440}}]'
disp_lap='[{"index":1,"uuid":"BUILTIN","has-focus":true,"frame":{"x":0,"y":0,"w":1710,"h":1112}}]'
disp_main='[{"index":1,"uuid":"EXT","has-focus":false,"frame":{"x":0,"y":0,"w":2560,"h":1440}},
 {"index":2,"uuid":"BUILTIN","has-focus":true,"frame":{"x":2560,"y":300,"w":1710,"h":1112}}]'
spaces_std='[{"id":11,"display":2,"is-visible":true},{"id":10,"display":1,"is-visible":true}]'
spaces_lap='[{"id":10,"display":1,"is-visible":true}]'
spaces_main='[{"id":11,"display":1,"is-visible":true},{"id":10,"display":2,"is-visible":true}]'

D=$disp_std; S=$spaces_std
# mk id disp x y w h focus [app]  (x relativ zu Bildschirm 2 = +1710 bei Standardanordnung)
mk() {
  local out='[' sep=''
  while [ $# -ge 7 ]; do
    local app=Term; case $1 in 38) app=Calendar ;; esac
    local x=$3; [ "$2" = 2 ] && [ "$D" = "$disp_std" ] && x=$(( $3 + 1710 ))
    local foc=false; [ "$7" = 1 ] && foc=true
    out+="$sep{\"id\":$1,\"app\":\"$app\",\"display\":$2,\"frame\":{\"x\":$x,\"y\":$4,\"w\":$5,\"h\":$6},\"has-focus\":$foc,\"is-visible\":true,\"is-minimized\":false,\"is-hidden\":false,\"subrole\":\"AXStandardWindow\",\"is-native-fullscreen\":false}"
    sep=','; shift 7
  done
  W="$out]"
}
# t "Name" Zustand Aktion  (W, D, S gesetzt)
t() {
  local name=$1 st=$2 act=$3
  case $ABSICHT in *"|$name|"*|*"|$name:$act|"*) skipped=$((skipped+1)); return ;; esac
  for d in "$A" "$B"; do printf '%s' "$D" >"$d/displays.json"; printf '%s' "$S" >"$d/spaces.json"; printf '%s' "$W" >"$d/windows.json"; printf '%s' "$st" >"$d/state.json"; done
  local ra rb sa sb
  ra=$(YC_TEST=$A "$REF" "$act" 2>&1 | sort); rb=$("$SW" --simulate "$B" "$act" 2>&1 | sort)
  sa=$(jq -S -c . "$A/state.json" 2>/dev/null); sb=$(jq -S -c . "$B/state.json" 2>/dev/null)
  [ -n "$ra" ] && nonempty=$((nonempty+1))
  if [ "$ra" = "$rb" ] && [ "$sa" = "$sb" ]; then pass=$((pass+1))
  else fail=$((fail+1)); echo "✗ $name ($act)"; diff <(echo "$ra"; echo "state $sa") <(echo "$rb"; echo "state $sb") | sed 's/^/    /'; fi
}

# --- externer Monitor: Stapel ---
mk 1 1 100 100 800 600 1  2 2 0 25 640 707 0  3 2 0 732 640 708 0  4 2 640 25 1280 707 0  5 2 1920 25 640 1415 0
for a in tl tc tr bl bc br center left right q1 q2 q3 q4; do t "Laptopfenster→extern" '{}' $a; done
mk 1 1 100 100 800 600 0  2 2 0 25 640 707 1  3 2 0 732 640 708 0  4 2 640 25 1280 707 0  5 2 1920 25 640 1415 0
t "tl umschalten" '{}' tl; t "bl umsortieren" '{}' bl; t "tr wechseln" '{}' tr
mk 2 2 0 25 853 707 0  3 2 0 732 853 708 0  4 2 853 25 1066 707 1  5 2 1920 25 640 1415 0
t "Mitte gemischt" '{"11":[4,3]}' tc
mk 2 2 0 25 640 707 0  3 2 0 732 640 708 0  4 2 640 25 1280 707 1  5 2 1920 25 640 1415 0
t "Mitte ½→⅓" '{"11":[3,3]}' tc
mk 4 2 640 25 1280 1415 1; t "center allein" '{}' center
mk 4 2 853 25 853 1415 1; t "center ⅓" '{}' center
mk 2 2 0 25 853 1415 0  5 2 1707 25 853 1415 0  9 2 300 300 900 700 1; t "Space in Mitte" '{"11":[4,4]}' center
mk 2 2 0 25 853 1415 0  4 2 853 25 853 707 0  9 2 853 732 853 708 1; t "Space Mitte umschalten" '{"11":[4,4]}' center
mk 4 2 640 25 1280 1415 0  9 2 300 300 900 700 1; t "left einreihen" '{}' left; t "right einreihen" '{}' right
mk 4 2 640 25 1280 1415 0  2 2 0 25 640 1415 0  9 2 300 300 900 700 1; t "left zu zweit" '{}' left
mk 4 2 640 25 1280 1415 0  2 2 0 25 640 707 0  3 2 0 732 640 708 0  9 2 300 300 900 700 1; t "left zu dritt" '{}' left
mk 4 2 640 25 1280 1415 0  2 2 0 25 640 707 0  3 2 0 732 640 708 1; t "left schon drin" '{}' left
mk 2 2 0 25 640 707 0  9 2 300 300 900 700 1; t "extern Zyklus" '{}' left
mk 5 2 1707 25 853 707 0  9 2 1707 732 853 708 1; t "right Zyklus Mitte leer" '{"11":[4,4]}' right
mk 2 2 0 25 853 1415 0  4 2 853 25 853 1415 0  9 2 1707 25 853 1415 1; t "Space aus rechts" '{"11":[4,4]}' center
mk 2 2 0 25 853 707 0  9 2 0 732 853 708 1  5 2 1707 25 853 1415 0; t "tr aus links" '{"11":[4,4]}' tr
mk 5 2 1707 25 853 471 0  9 2 1707 496 853 471 1  8 2 1707 967 853 471 0; t "tl aus Dreierstapel" '{"11":[4,4]}' tl
# --- restack ---
mk 2 2 0 25 640 707 0  3 2 0 732 640 708 0  5 2 1707 25 853 707 0; t "restack Lücke" '{"11":[3,4]}' restack
mk 2 2 0 25 640 707 0  3 2 0 732 640 708 0  5 2 1707 25 853 1415 0; t "restack ok" '{"11":[3,4]}' restack
mk 5 2 1707 25 853 471 0  8 2 1707 967 853 471 0; t "restack Dreier→Zweier" '{"11":[4,4]}' restack
# --- Laptop ---
D=$disp_std; S=$spaces_std
mk 1 1 200 200 800 600 1; t "Laptop frei" '{"L10":6}' left
mk 1 1 0 37 855 1075 1  2 1 855 37 855 1075 0; t "Laptop ½→⅔" '{"L10":6}' right; t "Laptop eigene Seite" '{"L10":6}' left
mk 1 1 0 37 1140 1075 1  2 1 1140 37 570 1075 0; t "Laptop ⅔ Seitenwechsel" '{"L10":8}' right
mk 1 1 0 37 570 1075 1  2 1 570 37 1140 1075 0; t "Laptop ⅓ eigene" '{"L10":4}' left
mk 2 1 855 37 855 1075 1; t "Laptop Gegenseite frei" '{"L10":6}' left; t "Laptop rechts eigene" '{"L10":6}' right
mk 9 1 300 300 500 400 1  5 1 0 40 1710 1072 0; t "Laptop Vollbild dahinter" '{"L10":6}' left
mk 1 1 0 40 855 536 1  3 1 0 576 855 536 0  2 1 855 40 855 1072 0; t "Laptop Viertel" '{"L10":6}' left
mk 38 1 0 37 1140 1075 1  2 1 1140 37 570 1075 0; t "Kalender ⅔→⅓" '{"L10":8}' left
mk 38 1 570 37 1140 1075 1  2 1 0 37 570 1075 0; t "Kalender rechts ⅔→⅓" '{"L10":4}' right
mk 38 1 1030 37 680 1075 1  2 1 0 37 1140 1075 0; t "Kalender rechts ⅓→½" '{"L10":8}' right
# --- nur Laptop ---
D=$disp_lap; S=$spaces_lap
mk 9 1 300 300 500 400 1; for a in tl tc center left q1; do t "nur Laptop" '{}' $a; done
# --- externer als Hauptbildschirm ---
D=$disp_main; S=$spaces_main
mk 9 2 2860 600 500 400 1; for a in tl center left; do t "extern im Ursprung" '{}' $a; done

echo "parity: $pass ok, $fail abweichend ($nonempty mit Befehlen, $skipped bewusst geändert)"
[ $fail -eq 0 ]
