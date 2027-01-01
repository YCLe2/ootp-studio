# OOTP Studio

KBO를 제외한 리그의 구단을 운영하는 사용자를 위한 OOTP 27 보조 도구와 확장 에디터입니다.

[개발 계획](plan/03-delivery/milestones.csv) · [작업 목록](https://github.com/YCLe2/ootp-studio/issues) · [마일스톤](https://github.com/YCLe2/ootp-studio/milestones) · [자동 검사](https://github.com/YCLe2/ootp-studio/actions/workflows/offline.yml)

## 개발 상태

2단계 개발 중입니다. [조회 전용 서버](plan/02-pipeline/readonly.txt), 담당 팀·리그 확인, [게임 연결부](plan/02-pipeline/game-host.txt)를 검증했습니다. 산하 팀을 직접 맡은 세이브는 지원하지 않습니다. 격리한 실제 게임에서는 구단을 확인했고, KBO 차단은 모의 입력으로만 확인했습니다. 기존 엔진과 설치 도구는 참조용으로 포함되어 있습니다. 현재 main은 개발 기준본이며 설치용 릴리스가 아닙니다.

- [제품 범위](plan/01-scope/product.txt)와 [폴더 안내](START.txt)
- [1단계 조사](plan/01-scope/phase1.txt)와 [통신 함수 분류](src/studio/shared/connection/calls.csv)
- 작업 기록: [Editor](reviews/worklog/editor.md), [Assistant](reviews/worklog/assistant.md), [2027-01-01까지](reviews/worklog.md)
- [역할 분담과 협업 절차](AGENTS.md), [구현 절차](CLAUDE.md)

## 로컬 검사

macOS에서 Git, Python 3, Xcode Command Line Tools를 사용합니다. 아래 기본 검사는 OOTP나 Claude 로그인 없이 실행됩니다.

```sh
git config --local core.hooksPath .githooks
bash tests/check-offline.sh
python3 tools/test-develop.py
```

새로 복제한 저장소에서는 origin이 이 저장소를 가리킵니다. 최초 작업 Mac에서는 studio가 이 저장소이고 origin은 구형 저장소입니다. 푸시 전에 대상 URL을 확인합니다.
