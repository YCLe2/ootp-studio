# Claude Code 구현 요청

Claude Opus 5.6은 지정된 작업본에서 허용된 소스와 테스트만 작성한다. Git, 네트워크, 게임, 설치, 저장본과 학습 자료는 직접 다루지 않는다. Codex에 변경 이유, 검증 명령, 예상 결과와 불확실한 점을 반환한다.

## Codex가 실행할 절차

1. 프로젝트 밖의 개인 임시 폴더에 task.txt를 만든다. 목표, 재현 조건, 수정 가능 경로, 읽기 전용 참고 파일, 금지 동작, 통과 기준을 적는다. 인증 정보와 개인 자료가 없는지 내용까지 확인한다.
2. 깨끗한 작업 브랜치에서 아래 예시의 경로를 작업에 맞게 바꾼다. WORK는 저장소 바깥에 만든 임시 폴더다.

```sh
python3 tools/claude-develop.py "$WORK/task.txt" \
  --edit tests/studio/integration/eligibility.c \
  --read src/studio/shared/connection/eligibility.h \
  --output "$WORK/result"
git apply --stat "$WORK/result/changes.patch"
git apply --check "$WORK/result/changes.patch"
```

3. 개발 도구는 지정 파일의 복사본과 기존 CLI 로그인을 사용한다. 도구 권한과 파일 검사는 운영체제 수준의 격리를 보장하지 않는다. 변경 패치를 자동 적용하거나 실행하지 않는다.
4. Codex가 report.txt의 모델, HEAD, 권한 거절과 미수정 파일을 대조하고 패치 전체를 읽는다. 승인한 변경만 같은 기준 커밋에 git apply로 적용한다. git diff와 새 파일을 확인하고 README의 검사를 실행한다.
5. 독립 자문이 필요할 때만 python3 tools/claude-review.py design "$WORK/review.txt" design-번호.txt 로 읽기 전용 응답을 받는다. 기존 보고서를 덮어쓰지 않는다. 민감한 내용과 모델 주장은 검증 전 공유하지 않는다.
