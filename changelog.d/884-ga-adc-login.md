### 새 기능
- ga: 서비스 계정 키가 없으면 gcloud 개인 로그인(Application Default Credentials)으로 GA를 조회한다. `gcloud auth application-default login --scopes=https://www.googleapis.com/auth/analytics.readonly,https://www.googleapis.com/auth/cloud-platform`로 로그인하면 되고, 어느 인증도 없으면 두 방법을 안내하고 exit 2로 끝난다. #884
