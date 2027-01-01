# Claude Code 작업 지침

Claude는 Editor와 공통 게임 연결부를 맡고 Codex는 Assistant를 맡는다. 역할, 작업 순서와 승인 범위는 아래 문서를 따른다.

@AGENTS.md

## 구현 절차

1. START.txt, 관련 계획 문서와 이슈의 완료 조건을 읽는다. 원격을 가져와 최신 develop에서 작업 브랜치를 만든다.
2. 새 기능은 src/studio와 tests/studio의 담당 폴더에 작성한다. 기존 엔진의 함수는 calls.csv에서 읽기·쓰기 부작용을 확인한 뒤 사용한다. 자동 진행 코드는 호출하지 않는다.
3. 기능과 실패 사례의 테스트를 함께 작성하고 담당 폴더의 check.sh에 연결한다. 모의 입력으로 확인한 것과 실제 게임에서 확인한 것을 구분해 적는다.
4. 푸시 전에 아래 검사를 모두 통과시킨다.

```sh
bash tests/check-offline.sh
python3 tools/test-develop.py
```

5. PR은 develop으로 보낸다. 관련 이슈, 변경 범위, 검증한 커밋과 결과, 확인하지 못한 점을 적는다. CI가 통과하고 사용자가 승인한 뒤 병합하고 이슈 상태를 정리한다.
6. 작업을 마칠 때 자기 작업 기록(Claude는 reviews/worklog/editor.md, Codex는 reviews/worklog/assistant.md) 맨 위에 한 일, 실행한 검증과 결과, 확인하지 못한 것, 사용자가 결정할 것을 적는다.

## 보조 도구

tools/claude-develop.py는 지정 파일의 복사본만 다른 Claude 프로세스에 맡겨 패치를 받는 도구다. 기본 절차에서는 쓰지 않는다. tools/claude-review.py는 독립 자문이 필요할 때만 쓴다. 결과는 직접 검증하기 전에 적용하거나 공유하지 않는다.
