#!/bin/zsh
# Remove the OOTP Studio app (and, from older versions, the start script in Steam's game).
#   uninstall.sh          remove the editor, keep settings and growth history
#   uninstall.sh --all    also delete settings and history
set -u
RUNTIME="$HOME/Library/Application Support/OOTP27 Editor"
AGENT_ID="com.ootp27editor.autostart"; AGENT="$HOME/Library/LaunchAgents/$AGENT_ID.plist"
UPDATER="$RUNTIME/OOTP27 Editor Updater.app/Contents/MacOS/OOTP27 Editor Updater"
launchctl bootout "gui/$(id -u)/$AGENT_ID" 2>/dev/null || launchctl unload "$AGENT" 2>/dev/null
rm -f "$AGENT"
rm -rf "${EDITOR_APPS:-/Applications}/OOTP Studio.app"
if [[ -x "$UPDATER" ]] && ! "$UPDATER" --restore; then
  echo "원래 실행 파일을 되돌리지 못했어요. Steam에서 OOTP 27 → 속성 → 설치된 파일 → ‘게임 파일 무결성 확인’을 하면 원래대로 돌아와요."
fi
if [[ "${1:-}" == --all ]]; then rm -rf "$RUNTIME"; echo "설정과 기록까지 모두 지웠어요."
else rm -rf "$RUNTIME/ootp27-editor.dylib" "$RUNTIME/OOTP27 Editor Updater.app" "$RUNTIME/game"; echo "에디터를 지웠어요. 설정과 기록은 $RUNTIME 에 남아 있어요."; fi
