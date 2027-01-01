#!/bin/bash
# The clone and the sandbox that test games run in, tried on a made-up home with a made-up Steam game. Starts no game and
# never reads the real folders. What the "game" does when it quits comes from tests/studio/live/temp_folder.py.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$(mktemp -d /private/tmp/ootp-box.XXXXXXXX); trap 'rm -rf "$root"' EXIT
export HOME="$root/home"
steam="$HOME/Library/Application Support/Steam/steamapps"; real="$steam/common/Out of the Park Baseball 27"
app="$real/OOTP Baseball 27.app/Contents"; installed="$HOME/Library/Application Support/OOTP27 Editor"
mkdir -p "$real/data/stats" "$app/MacOS" "$app/Frameworks/x/Versions/A" "$installed/game" "$root/precious"
echo odb > "$real/data/stats/historical_database.odb"; echo exe > "$app/MacOS/OOTP Baseball 27"; echo acf > "$steam/appmanifest_4045750.acf"
ln -s A "$app/Frameworks/x/Versions/Current"; ln -s "$real/data" "$installed/game/data"; echo keep > "$root/precious/file"
. tests/live/isolate.sh
fail() { echo "FAIL $1" >&2; exit 1; }
outside() { (cd "$root" && find home precious -exec stat -f '%N %z %m %i' {} + | sort); }
before=$(outside)
n=0
new() { n=$((n + 1)); work="$root/w$n"; mkdir "$work"; isolate "$work" || fail "a good clone was refused"; game="$ISO_R/game"; cache="$ISO_HOME/Library/Caches/Out of the Park Developments/OOTP Baseball 27"; }
# refuses <words> <what>: no command starts any more
refuses() { local said; if said=$(boxed "$work" /usr/bin/true 2>&1); then fail "started with $2"; fi; [[ "$said" == *"$1"* ]] || fail "$2: $said"; }
quit='import sys, pathlib; sys.path.insert(0, sys.argv[1]); import temp_folder as t; t.empty(t.temp_folder(*map(pathlib.Path, sys.argv[2:])))'
quits() { "$1" "$work" python3 -B -c "$quit" "$PWD/tests/studio/live" "$ISO_HOME" "$game"; }

# A clone as it should be: quitting empties the cache only, and the record agrees.
new; [[ -z $(find "$game" "$ISO_STEAM" -type l ! -path '*.app/*') ]] || fail "the clone still has a data link"
python3 -I tests/live/box.py record "$work" "$real" "$installed"
echo x > "$cache/sound"; boxed "$work" /usr/bin/touch "$game/data/live_start/x" "$game/temp/x"
quits boxed; [[ -z $(ls -A "$cache") ]] || fail "the cache was not emptied"
python3 -I tests/live/box.py compare "$work" || fail "the record differs after a normal end"

# Nothing in the game's folders, above them or outside can be changed, moved or reached through a link.
deny() { if boxed "$work" "$@" 2>/dev/null; then fail "allowed: $*"; fi; }
for target in "$game/data" "$game/OOTP Baseball 27.app" "$ISO_STEAM/data/stats" "$real/data" "$installed" "$root/precious"; do deny /bin/rm -rf "$target"; done
for target in "$ISO_R" "$game" "$game/temp" "$ISO_STEAM" "$ISO_HOME" "$ISO_HOME/Library" "$ISO_HOME/Library/Caches" "$cache" "$work/guard"; do deny /bin/mv "$target" "$work/away"; done
deny /bin/sh -c 'echo >> "$1"' sh "$work/box.sb"; deny /bin/sh -c 'echo >> "$1"' sh "$work/guard/before.json"
deny /bin/ln "$root/precious/file" "$work/hard"
boxed "$work" /bin/ln -s "$root/precious" "$ISO_HOME/link"; refuses "바깥을 가리키는 링크" "a link made by the last run"
if box_run "$work" /bin/sh -c 'rm "$1/link/file"' sh "$ISO_HOME" 2>/dev/null; then fail "erased through a link"; fi
[[ "$(outside)" == "$before" ]] || fail "something outside changed"

# Each way in which the game would lose its temp folder is refused before a start. Started all the same, it erases nothing.
for broken in 'rm -r "$cache"' 'rm -r "$ISO_HOME/Library/Caches"' 'rm -r "$game/temp"' 'rm -r "$cache"; echo x > "$cache"'; do
    new; eval "$broken"; refuses "폴더가 없음" "$broken"
done
new; rm -r "$ISO_HOME/Library/Caches" "$game/temp"; python3 -I tests/live/box.py record "$work"; quits box_run
python3 -I tests/live/box.py compare "$work" || fail "the sandbox let the game's folder be emptied"

# Links: in the way to a folder, in a folder that gets emptied, relative and out, and a second name of a file.
new; mv "$ISO_HOME/Library/Caches" "$work/c"; ln -s "$work/c" "$ISO_HOME/Library/Caches"; refuses "경로에 링크가 있음" "a link on the way"
new; rm -r "$game/data/"; ln -s "$ISO_STEAM/data" "$game/data"; refuses "경로에 링크가 있음" "the data link"
new; ln -s "$game/data" "$cache/l"; refuses "임시 폴더에 링크가 있음" "a link among the temp files"
new; ln -s ../../precious "$ISO_HOME/l"; refuses "바깥을 가리키는 링크" "a relative link"
new; ln -s "$work/nothing/../../../precious" "$ISO_HOME/l"; refuses "바깥을 가리키는 링크" "a broken link that leads out"
new; ln "$root/precious/file" "$ISO_HOME/h"; refuses "다른 이름이 있는 파일" "a second name of a file outside"; rm "$ISO_HOME/h"
ln -s "$work" "$root/wl"; if python3 -I tests/live/box.py check "$root/wl" 2>/dev/null; then fail "a linked work folder"; fi
mkdir "$root/q\"q"; if isolate "$root/q\"q" > /dev/null; then fail "a quote in the work folder's name"; fi
if (HOME="$work/home" python3 -I tests/live/box.py check "$work" 2>/dev/null); then fail "a work folder around the user's home"; fi

# The record: every kind of change is said, in the clone and outside, also with the old size and time.
new; python3 -I tests/live/box.py record "$work" "$real"
differs() { local said; if said=$(python3 -I tests/live/box.py compare "$work" 2>&1); then fail "not noticed: $1"; fi; [[ "$said" == *"$1"* ]] || fail "$said"; }
file="$game/data/stats/historical_database.odb"
cp -p "$file" "$work/new"; mv "$work/new" "$file"; differs "바뀜"; rm "$file"; differs "없어짐"
echo x > "$game/new"; differs "생김"; rm -r "$game"; differs "없어짐 $game"
new; if python3 -I tests/live/box.py compare "$work" 2>/dev/null; then fail "compared without a record"; fi

# Saves that the game did not finish.
all="$ISO_HOME/Application Support/Out of the Park Developments/OOTP Baseball 27/saved_games"; save="$all/a.lg"; mkdir -p "$save"
core=(players teams coaches human_managers world names parks text_data retired)
fill() { mkdir -p "$1/news"; local part; for part in "${core[@]}"; do echo "$2" > "$1/$part.dat"; done; echo "$2" > "$1/news/n"; sleep 0.01; echo "$2" > "$1/flag_save_completed.dat"; }
saves() { python3 -I tests/live/box.py saves "$work" 2>/dev/null; }
if saves; then fail "a save without marks"; fi
fill "$save" 1; saves || fail "a finished save"
touch "$save/flag_save_started.dat"; if saves; then fail "a save that was still being written"; fi; rm "$save/flag_save_started.dat"
: > "$save/world.dat"; touch "$save/flag_save_completed.dat"; if saves; then fail "an empty core file"; fi
echo later > "$save/world.dat"; if saves; then fail "changed after it was finished"; fi

echo 1 > "$save/world.dat"; touch "$save/flag_save_completed.dat"; saves || fail "a repaired save"
# The marks are files of their own, written last.
odd() { local said; if said=$(python3 -I tests/live/box.py saves "$work" 2>&1); then fail "not noticed: $2"; fi; [[ "$said" == *"$1"* ]] || fail "$2: $said"; rm -rf "$save"; fill "$save" 1; saves || fail "after $2"; }
mark="$save/flag_save_completed.dat"
rm "$mark"; ln -s players.dat "$mark"; odd "보통 파일이 아닌 것이 든 세이브: flag_save_completed.dat" "a mark that is a link to a core file"
mv "$mark" "$save/done"; ln -s done "$mark"; odd "보통 파일이 아닌" "a mark that is a link to the real one"
rm "$mark"; ln -s nowhere "$mark"; odd "보통 파일이 아닌" "a mark that is a broken link"
rm "$mark"; mkfifo "$mark"; odd "보통 파일이 아닌" "a mark that is a pipe"
rm "$mark"; mkdir "$mark"; odd "보통 파일이 아닌" "a mark that is a folder"
rm "$mark"; ln "$save/retired.dat" "$mark"; odd "같은 파일" "a mark that is a core file by another name"
ln -s players.dat "$save/flag_save_started.dat"; odd "보통 파일이 아닌" "a first mark that is a link"
mkdir "$save/flag_save_started.dat"; odd "보통 파일이 아닌" "a first mark that is a folder"
: > "$save/flag_save_started.dat"; odd "저장이 끝나지 않은" "both marks"
rm "$save/teams.dat"; ln -s players.dat "$save/teams.dat"; touch "$mark"; odd "보통 파일이 아닌" "a core file that is a link"
ln -s ../players.dat "$save/news/l"; odd "보통 파일이 아닌 것이 든 세이브: news/l" "a link further down"
for part in "${core[@]}"; do touch -t 203001010000 "$save/$part.dat"; odd "완료 표시 뒤에 바뀐" "$part changed after the mark"; done
touch -t 203001010000 "$mark"; odd "미래" "a mark from the future"
touch -r "$save/retired.dat" "$mark"; for part in "${core[@]}"; do touch -r "$mark" "$save/$part.dat"; done; saves || fail "the same time is no change"
ln -s a.lg "$all/l.lg"; if saves; then fail "a save that is a link"; fi

# The saves before and after: what is gone, moved, damaged, saved on purpose or new.
kept() { new; all="$ISO_HOME/Application Support/Out of the Park Developments/OOTP Baseball 27/saved_games"; save="$all/a.lg"; fill "$save" 1; fill "$all/b b.lg" 1; mkdir "$save/temp"; python3 -I tests/live/box.py record "$work"; }
same() { python3 -I tests/live/box.py compare "$work" "$@" > "$root/said" 2>&1 || fail "refused: $(cat "$root/said")"; }
kept; same; echo x > "$save/temp/x"; same
rm -r "$save"; differs "기존 세이브가 없어짐: a.lg"
fill "$save" 1; differs "다른 것이 생김: a.lg"
kept; mv "$save" "$all/c.lg"; differs "옮겨짐: a.lg → c.lg"
kept; mv "$save" "$ISO_HOME/away"; differs "옮겨짐: a.lg → home/away"
kept; rm -r "$all"; differs "saved_games 폴더가 없어짐"; differs "없어짐: b b.lg"
kept; mv "$all" "$all.old"; ln -s "$all.old" "$all"; differs "폴더가 아님"
for part in "${core[@]}" flag_save_completed; do kept; rm "$save/$part.dat"; differs "바뀜: a.lg ($part.dat)"; done
kept; rm "$save/news/n"; differs "바뀜: a.lg (news/n)"
# The same size, time and file, and other contents: only the hash tells.
kept; python3 -I - "$save/world.dat" <<'X'
import os, sys
old = os.stat(sys.argv[1])
with open(sys.argv[1], "r+") as file: file.write("2")
os.utime(sys.argv[1], ns=(old.st_atime_ns, old.st_mtime_ns)); new = os.stat(sys.argv[1])
assert (old.st_size, old.st_mtime_ns, old.st_ino) == (new.st_size, new.st_mtime_ns, new.st_ino)
X
differs "바뀜: a.lg (world.dat)"
# A new save beside the old ones is fine, also when it is not named; one that is not finished is not.
kept; fill "$all/n.lg" 1; same; [[ $(cat "$root/said") == "새 세이브: n.lg" ]] || fail "$(cat "$root/said")"; rm "$all/n.lg/teams.dat"; differs "핵심 파일이 없거나 빈 세이브: teams.dat: n.lg"
kept; fill "$all/n.lg" 1; rm -r "$save"; differs "기존 세이브가 없어짐: a.lg"   # new and gone at once
# The game makes a folder with an empty temp when it leaves the start screen. Nothing more may be in it,
# and it is no excuse for a save that was there.
kept; mkdir -p "$all/n.lg/temp"; same; [[ $(cat "$root/said") == "빈 세이브 폴더가 생김: n.lg" ]] || fail "$(cat "$root/said")"; saves || fail "an empty save folder"
echo x > "$all/n.lg/temp/x"; differs "저장이 끝나지 않은 세이브: n.lg"; if saves; then fail "a file in temp"; fi
rm "$all/n.lg/temp/x"; mkdir "$all/n.lg/news"; differs "저장이 끝나지 않은 세이브: n.lg"
kept; mkdir -p "$all/n.lg/temp"; rm -r "$save"; mkdir -p "$save/temp"; differs "다른 것이 생김: a.lg"
kept; mkdir "$all/n.lg"; ln -s ../a.lg "$all/n.lg/temp"; differs "저장이 끝나지 않은 세이브: n.lg"   # a link in the place of temp
kept; find "$save" -type f -delete; rm -r "$save/news"; differs "저장하지 않은 세이브가 바뀜: a.lg"
# Saved on purpose: only the one that was named, and only if it is whole.
kept; sleep 0.01; fill "$save" 2; differs "저장하지 않은 세이브가 바뀜: a.lg"; same a.lg
named() { local said; if said=$(python3 -I tests/live/box.py compare "$work" a.lg 2>&1); then fail "not noticed: $1"; fi; [[ "$said" == *"$1"* ]] || fail "$said"; }
rm "$save/retired.dat"; named "핵심 파일이 없거나 빈 세이브: retired.dat: a.lg"
kept; find "$save" -type f -delete; rm -r "$save/news"; named "저장이 끝나지 않은 세이브: a.lg"
kept; named "저장되지 않음: a.lg"; rm -r "$save"; named "저장했다는 세이브가 없음: a.lg"
kept; sleep 0.01; fill "$save" 2; touch "$save/flag_save_started.dat"; named "저장이 끝나지 않은"
kept; sleep 0.01; fill "$save" 2; rm "$save/flag_save_completed.dat"; ln -s world.dat "$save/flag_save_completed.dat"; named "보통 파일이 아닌 것이 든 세이브: flag_save_completed.dat: a.lg"

# isolated.sh around a pretend game: how it ended is told apart, and a bad end closes the clone.
run() { bash tests/studio/live/isolated.sh "$@" 2>&1; }
game_is() { new; rm -rf "$game"; mkdir -p "$game/OOTP Baseball 27.app/Contents/MacOS" "$game/temp" "$game/data/live_start"; printf '#!/bin/sh\n%s\n' "$1" > "$ISO_GAME"; chmod +x "$ISO_GAME"; touch "$work/ready"; pid=$(run start "$work"); [[ "$pid" =~ ^[0-9]+$ ]] || fail "start: $pid"; }
ended() { for ((i = 0; i < 400; i++)); do [[ ! -s "$work/guard/ended" ]] || return 0; sleep 0.05; done; fail "the pretend game did not end"; }
said() { local out code=0; out=$(run finish "$work") || code=$?; [[ $code == "$1" && "$out" == *"$2"* ]] || fail "finish: $code $out"; }
game_is 'exec sleep 30'; said 1 "still running"; out=$(run start "$work") && fail "two games"; kill "$pid"; ended; said 0 "stopped with kill"
run start "$work" > /dev/null; kill "$(cat "$work/guard/started")"; ended; said 0 "nothing else changed"
game_is 'exit 0'; ended; said 0 "ended by itself"
# The system drops DYLD_* for its own programs, not for the game nor, on the CI machine, for /bin/sh. A program of ours shows it.
echo 'int main(void) { return 0; }' | clang -x c - -o "$root/program"
new; cp "$root/program" "$work/program"; rm -rf "$game/OOTP Baseball 27.app"; mkdir -p "${ISO_GAME%/*}"; cp "$root/program" "$ISO_GAME"; touch "$work/ready"; run start "$work" > /dev/null; ended; said 0 "ended by itself"
echo "$work/missing.dylib" > "$work/ready"; run start "$work" > /dev/null; ended; said 1 "ended abnormally"   # never without what setup built
game_is 'kill -SEGV $$'; ended; said 1 "ended abnormally"; out=$(run start "$work") && fail "started after a crash"
save="Application Support/Out of the Park Developments/OOTP Baseball 27/saved_games/a.lg"
game_is "mkdir -p \"\$HOME/$save\"; touch \"\$HOME/$save/flag_save_started.dat\"; kill -9 \$\$"; ended; said 1 "저장이 끝나지 않은"
game_is 'exit 0'; ended; echo x > "$game/new"; said 1 "생김"
rm "$game/new"; said 1 "rejected before"; rm "$work/guard/started"; refuses "다시 쓰지 않는 복제본" "a rejected clone"; out=$(run start "$work") && fail "started a rejected clone"
game_is 'exit 0'; ended; rm "$work/guard/ended"; said 1 "not known"

[[ "$(outside)" == "$before" ]] || fail "something outside changed"
echo "PASS the clone and the sandbox of test games (made-up files only)"
