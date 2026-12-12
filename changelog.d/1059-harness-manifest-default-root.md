### 버그 수정

- `harness-manifest.sh`는 `--root`를 생략하면 현재 git 저장소 루트(git 밖이면 현재 디렉터리)를 씁니다. 전에는 usage를 찍고 exit 2로 끝나 이 명령을 쓰는 Brief 검사가 수리 한도를 소모했습니다. (#1059)
