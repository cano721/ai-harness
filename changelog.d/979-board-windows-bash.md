### 버그 수정
- 보드: Windows에서 보드 서버가 `bash`를 WSL 런처(`System32\bash.exe`)로 불러 세션 목록이 비고 `/status.json`이 빈 응답으로 끊기던 문제를 고쳤습니다. 이제 PATH의 Git Bash `bash.exe`를 씁니다. (#979)
