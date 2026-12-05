### 새 기능
- `/ai-harness:setup`에 macOS용 선택 옵션 추가: Gradle 테스트·JavaExec JVM을 headless로 돌리는 전역 init script(`~/.gradle/init.d/ai-harness-headless.gradle`, `GRADLE_USER_HOME` 존중)를 설치·제거한다. 여러 worktree에서 `./gradlew test`를 돌려도 Dock에 Java 아이콘이 쌓이거나 포커스를 뺏기지 않는다. `setup.sh gradle-headless status|install|remove`, 사용자가 고친 사본·직접 둔 파일은 건드리지 않는다. (#787)
