#!/usr/bin/env bash
# 회귀 테스트 — 프레임워크 함정 감지(#885, #858 하위 1): framework-traps.sh가 Spring 설정에서
# 기본 트랜잭션 매니저로 등록된 ChainedTransactionManager를 @Bean 선언 단위로 찾아 [{id, file}]로 낸다.
# 다루는 파일: scripts/framework-traps.sh scripts/framework-traps
# 실행: bash tests/run.sh framework-traps
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TRAPS="$ROOT/scripts/framework-traps.sh"
TRAP_ID=chained-transaction-manager
JAVA_REL=src/main/java/com/example/TxConfig.java
KT_REL=src/main/kotlin/com/example/TxConfig.kt

# fixture root를 만들고 stdin을 rel 경로 파일로 쓴다.
fixture() { # name rel-path < content
  local dir="$TEST_TMP/$1"
  mkdir -p "$dir/$(dirname "$2")"
  cat >"$dir/$2"
  printf '%s' "$dir"
}
expect_hit() { # root rel-path message
  local out
  out="$("$TRAPS" --root "$1")" || fail "$3: exit $?"
  assert_eq "[{\"id\":\"$TRAP_ID\",\"file\":\"$2\"}]" "$out" "$3"
}
expect_none() { # root message
  local out
  out="$("$TRAPS" --root "$1")" || fail "$2: exit $?"
  assert_eq '[]' "$out" "$2"
}

# AC-1 Java @Primary ChainedTransactionManager 빈은 함정이다.
root="$(fixture java-primary "$JAVA_REL" <<'EOF'
package com.example;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Primary;
import org.springframework.data.transaction.ChainedTransactionManager;

@Configuration
public class TxConfig {
    @Primary @Bean
    public ChainedTransactionManager chainedTm(PlatformTransactionManager a, PlatformTransactionManager b) {
        return new ChainedTransactionManager(a, b);
    }
}
EOF
)"
expect_hit "$root" "$JAVA_REL" "java @Primary chained manager"
pass "AC-1 java @Primary ChainedTransactionManager is detected"

# AC-4 @Primary 기본 매니저가 단일 JpaTransactionManager면 함정이 아니다(Java·Kotlin).
root="$(fixture java-jpa "$JAVA_REL" <<'EOF'
package com.example;

@Configuration
public class TxConfig {
    @Primary
    @Bean
    public JpaTransactionManager transactionManager(EntityManagerFactory emf) {
        return new JpaTransactionManager(emf);
    }
}
EOF
)"
expect_none "$root" "java JpaTransactionManager is not a trap"
root="$(fixture kt-jpa "$KT_REL" <<'EOF'
package com.example

@Configuration
class TxConfig {
    @Primary
    @Bean
    fun transactionManager(emf: EntityManagerFactory): JpaTransactionManager = JpaTransactionManager(emf)
}
EOF
)"
expect_none "$root" "kotlin JpaTransactionManager is not a trap"
pass "AC-4 plain JpaTransactionManager yields []"

# AC-8 인자 오류는 exit 2와 stderr usage.
for args in "" "--root" "--root $TEST_TMP/missing-dir" "--bogus x"; do
  code=0
  # shellcheck disable=SC2086  # 인자 목록을 단어로 나눠 넘긴다
  err="$("$TRAPS" $args 2>&1 >/dev/null)" || code=$?
  assert_eq 2 "$code" "exit code for args [$args]"
  assert_contains "$err" "usage:" "usage on stderr for args [$args]"
done
pass "AC-8 argument errors exit 2 with usage"

# AC-2 Java 빈 이름 transactionManager(name=·value 위치 인자·메서드 이름)는 @Primary 없이도 함정이다.
root="$(fixture java-name-attr "$JAVA_REL" <<'EOF'
package com.example;

@Configuration
public class TxConfig {
    @Bean(name = "transactionManager")
    public ChainedTransactionManager chainedTm(PlatformTransactionManager a, PlatformTransactionManager b) {
        return new ChainedTransactionManager(a, b);
    }
}
EOF
)"
expect_hit "$root" "$JAVA_REL" "java @Bean(name = transactionManager)"
root="$(fixture java-name-value "$JAVA_REL" <<'EOF'
package com.example;

@Configuration
public class TxConfig {
    @Bean("transactionManager")
    public PlatformTransactionManager chainedTm(PlatformTransactionManager a, PlatformTransactionManager b) {
        return new ChainedTransactionManager(a, b);
    }
}
EOF
)"
expect_hit "$root" "$JAVA_REL" "java @Bean(\"transactionManager\") creating a chain"
root="$(fixture java-name-array "$JAVA_REL" <<'EOF'
package com.example;

@Configuration
public class TxConfig {
    @Bean(name = {"txm", "transactionManager"}, autowireCandidate = true)
    public ChainedTransactionManager chainedTm(PlatformTransactionManager a) {
        return new ChainedTransactionManager(a);
    }
}
EOF
)"
expect_hit "$root" "$JAVA_REL" "java @Bean name array"
root="$(fixture java-name-method "$JAVA_REL" <<'EOF'
package com.example;

@Configuration
public class TxConfig {
    @Bean
    public ChainedTransactionManager transactionManager(PlatformTransactionManager a, PlatformTransactionManager b) {
        return new ChainedTransactionManager(a, b);
    }
}
EOF
)"
expect_hit "$root" "$JAVA_REL" "java method name transactionManager"
pass "AC-2 java bean name transactionManager is detected"

# AC-3 Kotlin: @Primary + 반환 타입, 메서드 이름 transactionManager + 식 본문 생성.
root="$(fixture kt-primary "$KT_REL" <<'EOF'
package com.example

@Configuration
class TxConfig {
    @Primary
    @Bean
    fun chainedTm(a: PlatformTransactionManager, b: PlatformTransactionManager): ChainedTransactionManager {
        return ChainedTransactionManager(a, b)
    }
}
EOF
)"
expect_hit "$root" "$KT_REL" "kotlin @Primary chained manager"
root="$(fixture kt-name "$KT_REL" <<'EOF'
package com.example

@Configuration
class TxConfig {
    @Bean
    fun transactionManager(a: PlatformTransactionManager, b: PlatformTransactionManager) = ChainedTransactionManager(a, b)
}
EOF
)"
expect_hit "$root" "$KT_REL" "kotlin fun transactionManager = ChainedTransactionManager(...)"
root="$(fixture kt-name-array "$KT_REL" <<'EOF'
package com.example

@Configuration
class TxConfig {
    @Bean(name = ["transactionManager"])
    fun chained(a: PlatformTransactionManager): PlatformTransactionManager = ChainedTransactionManager(a)
}
EOF
)"
expect_hit "$root" "$KT_REL" "kotlin @Bean(name = [transactionManager])"
pass "AC-3 kotlin chained manager is detected"

# AC-5 판정 단위는 @Bean 선언 하나다: @Primary가 Jpa 빈에 붙고 체인 빈은 이름이 다르면 함정이 아니다.
# 체인 빈의 파라미터 이름이 transactionManager여도 빈 이름은 메서드 이름이다. 주석 안의 @Primary도 무시한다.
root="$(fixture java-split "$JAVA_REL" <<'EOF'
package com.example;

@Configuration
public class TxConfig {
    @Primary
    @Bean
    public JpaTransactionManager jpaTransactionManager(EntityManagerFactory emf) {
        return new JpaTransactionManager(emf);
    }

    // @Primary
    @Bean
    public ChainedTransactionManager chainedTransactionManager(PlatformTransactionManager transactionManager) {
        return new ChainedTransactionManager(transactionManager);
    }
}
EOF
)"
expect_none "$root" "java chain without @Primary next to @Primary Jpa"
root="$(fixture kt-split "$KT_REL" <<'EOF'
package com.example

@Configuration
class TxConfig {
    @Bean
    fun chainedTransactionManager(a: PlatformTransactionManager) = ChainedTransactionManager(a)

    @Primary
    @Bean
    fun transactionManager(emf: EntityManagerFactory): JpaTransactionManager = JpaTransactionManager(emf)
}
EOF
)"
expect_none "$root" "kotlin chain without @Primary before @Primary Jpa"
pass "AC-5 conditions are judged per @Bean declaration"

# AC-6 src/test 아래 코드는 보지 않는다. 모듈 하위 */src/main은 본다.
root="$(fixture test-only src/test/java/com/example/TxConfig.java <<'EOF'
package com.example;

@Configuration
public class TxConfig {
    @Primary @Bean
    public ChainedTransactionManager chainedTm(PlatformTransactionManager a) {
        return new ChainedTransactionManager(a);
    }
}
EOF
)"
expect_none "$root" "src/test is ignored"
mkdir -p "$root/api/src/main/java/com/example"
cp "$root/src/test/java/com/example/TxConfig.java" "$root/api/src/main/java/com/example/TxConfig.java"
expect_hit "$root" "api/$JAVA_REL" "module src/main is scanned"
pass "AC-6 src/test is ignored and module src/main is scanned"

# AC-7 소스가 없는 root는 [] / exit 0.
mkdir -p "$TEST_TMP/empty-root"
expect_none "$TEST_TMP/empty-root" "empty root"
pass "AC-7 empty root yields []"

# AC-9 기본 정의 형식과, 코드 수정 없이 정의 파일만 더해 함정을 늘릴 수 있는지.
DEF="$ROOT/scripts/framework-traps/$TRAP_ID.json"
assert_file "$DEF"
assert_eq true "$(jq --arg id "$TRAP_ID" '.id == $id
  and (.title | type == "string" and length > 0)
  and (.detect | type == "object" and length > 0)
  and (.convention | type == "string" and length > 0)
  and (.review_check | type == "string" and length > 0)' "$DEF")" "default definition fields"
EXT_DIR="$TEST_TMP/traps-ext"
mkdir -p "$EXT_DIR"
cp "$DEF" "$EXT_DIR/$TRAP_ID.json"
jq '.id = "chained-tm-copy"' "$DEF" >"$EXT_DIR/chained-tm-copy.json"
out="$(HM_FRAMEWORK_TRAPS_DIR="$EXT_DIR" "$TRAPS" --root "$TEST_TMP/java-primary")"
assert_eq "[{\"id\":\"$TRAP_ID\",\"file\":\"$JAVA_REL\"},{\"id\":\"chained-tm-copy\",\"file\":\"$JAVA_REL\"}]" \
  "$(jq -c 'sort_by(.id) | reverse' <<<"$out")" "added definition is detected without code change"
assert_eq "$(jq -c 'sort_by(.id, .file)' <<<"$out")" "$out" "output is sorted by id, file"
pass "AC-9 definitions are one file per trap and extensible"

finish_tests
