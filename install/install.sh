#!/bin/zsh
# OOTP Studio installer: the editor library, the game copy it runs, and "OOTP Studio.app".
# Safe to run again. Steam's game files stay as Steam wrote them.
set -u
RUNTIME="$HOME/Library/Application Support/OOTP27 Editor"
STEAM_APP="$HOME/Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27/OOTP Baseball 27.app"
STEAM_EXE="$STEAM_APP/Contents/MacOS/OOTP Baseball 27"
APPS="${EDITOR_APPS:-/Applications}"
AGENT_ID="com.ootp27editor.autostart"; AGENT="$HOME/Library/LaunchAgents/$AGENT_ID.plist"
UPDATER_APP="$RUNTIME/OOTP27 Editor Updater.app"; UPDATER="$UPDATER_APP/Contents/MacOS/OOTP27 Editor Updater"
SRC="${0:A:h}"
mkdir -p "$RUNTIME"
log() { print -r -- "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$RUNTIME/install.log"; print -r -- "$*"; }
pick() { for c in "$SRC/$1" "$SRC/../build/$1"; do [[ -e $c ]] && { print -r -- "${c:A}"; return; }; done; }
scripted() { head -c 300 "$STEAM_EXE" 2>/dev/null | grep -aq "OOTP27 Editor launcher"; }

[[ -d "$STEAM_APP" ]] || { log "OOTP 27이 설치된 Steam 폴더를 찾지 못했어요."; exit 1; }
lib=$(pick ootp27-editor.dylib); main=$(pick "OOTP Studio.app"); upd=$(pick "OOTP27 Editor Updater.app")
[[ -n $lib && -n $main && -n $upd ]] || { log "설치 파일을 찾지 못했어요. 먼저 build.sh를 실행해 주세요."; exit 1; }
[[ $lib == "$RUNTIME/ootp27-editor.dylib" ]] || { cp -f "$lib" "$RUNTIME/ootp27-editor.dylib.new" && mv -f "$RUNTIME/ootp27-editor.dylib.new" "$RUNTIME/ootp27-editor.dylib"; }
[[ -x "$UPDATER" ]] || ditto "$upd" "$UPDATER_APP"   # an installed one is kept: macOS ties its permission to that very file
for f in install.sh uninstall.sh; do [[ "$SRC/$f" -ef "$RUNTIME/$f" ]] || cp -f "$SRC/$f" "$RUNTIME/$f"; done
chmod 755 "$RUNTIME/install.sh" "$RUNTIME/uninstall.sh"

# Earlier versions put a start script in place of Steam's executable and watched it: take both out.
launchctl bootout "gui/$(id -u)/$AGENT_ID" 2>/dev/null
rm -f "$AGENT"
if scripted; then
  "$UPDATER" --restore
  if scripted; then   # macOS lets only the helper itself change another app: have launchd run it
    once="$RUNTIME/restore.plist"
    plutil -create xml1 "$once" && plutil -insert Label -string com.ootp27editor.restore "$once" && plutil -insert RunAtLoad -bool true "$once" &&
      plutil -insert ProgramArguments -json '[]' "$once" && plutil -insert ProgramArguments.0 -string "$UPDATER" "$once" && plutil -insert ProgramArguments.1 -string --restore "$once"
    launchctl bootstrap "gui/$(id -u)" "$once"
    for i in {1..20}; do scripted || break; sleep 1; done
    launchctl bootout "gui/$(id -u)/com.ootp27editor.restore" 2>/dev/null; rm -f "$once"
  fi
  scripted && { log "Steam의 게임 실행 파일을 되돌리지 못했어요. Steam에서 게임 파일 무결성 확인을 한 뒤 다시 설치해 주세요."; exit 1; }
fi
"$UPDATER" --sync-only || { log "게임 복사본을 만들지 못했어요."; exit 1; }
fresh="$APPS/.OOTP27EditorNew.app"; rm -rf "$fresh"   # whole before it takes the old one's place: a running app starts again when its file changes
ditto "$main" "$fresh" && rm -rf "$APPS/OOTP Studio.app" && mv "$fresh" "$APPS/OOTP Studio.app" || { log "앱을 설치하지 못했어요."; exit 1; }
log "설치 완료. 응용 프로그램의 ‘OOTP Studio’로 게임을 켜면 에디터를 쓸 수 있어요. Steam에서 켜면 원래 게임만 켜져요."
