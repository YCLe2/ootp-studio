# Editor와 공통 연결부 작업 기록 (Claude)

최신 항목을 맨 위에 적는다. 한 일, 실행한 검증과 결과, 확인하지 못한 것, 사용자가 결정할 것을 적는다.
이전 기록은 [worklog.md](../worklog.md)에 있다.

## 2027-01-01 · 두 담당자 체제로 전환

브랜치 `feature/editor-two-developers`. 사용자의 결정으로 팀장 체제를 끝내고 Claude는 Editor와 공통 연결부를, Codex는 Assistant를 맡는다.

- AGENTS.md에 역할, 병렬 개발 규칙, 공통 연결부 관리 원칙을 적었다. CLAUDE.md, START.txt, README.md, PR 양식을 맞췄다.
- 모든 PR은 사용자가 승인한 뒤에만 병합한다. CI만 통과하면 병합하던 규칙을 없앴다.
- 함께 고치다 충돌할 파일을 나눴다. 작업 기록은 담당별 파일로, 시험은 담당 폴더의 check.sh로 옮겼다. 앱의 소스 목록은 폴더에서 찾는다.
- 기존 기록과 그 안의 결정은 이력으로 남겼다. 제품 코드는 바꾸지 않았다.

검증: `bash tests/check-offline.sh`, `python3 tools/test-develop.py`, `git diff --check` 통과. 실행하는 검사의 종류와 수는 그대로다.

사용자가 결정할 것: 이 PR의 병합. 게임을 켤 수 있는 주체를 "Claude Code의 주 세션"에서 "담당자의 주 세션"으로 넓혔다. 게임은 여전히 한 번에 하나만 켠다.
