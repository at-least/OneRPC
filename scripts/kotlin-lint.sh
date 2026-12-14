#!/usr/bin/env bash
set -euo pipefail
usage="usage: scripts/kotlin-lint.sh lint|format"
[ $# -eq 1 ] || { echo "$usage" >&2; exit 2; }
mode=$1
cd "$(dirname "$0")/../integration/kotlin"

# The tools are jars run by java, each fetched once at its pinned version and checked against its sha256 before it
# is kept: a run after the first needs no network, and build.gradle.kts gains no plugin.
tools="${XDG_CACHE_HOME:-$HOME/.cache}/onerpc-gate"
fetch() { # file url sha256
  [ ! -f "$tools/$1" ] || return 0
  mkdir -p "$tools"
  local part
  part=$(mktemp "$tools/$1.XXXXXX")
  curl -fsSL -o "$part" "$2" || { rm -f "$part"; echo "kotlin-lint: $2 was not fetched" >&2; exit 1; }
  if [ "$(sha256sum "$part" | cut -d' ' -f1)" != "$3" ]; then
    rm -f "$part"
    echo "kotlin-lint: $2 is not the file its sha256 names" >&2
    exit 1
  fi
  mv "$part" "$tools/$1"
}
maven=https://repo1.maven.org/maven2
fetch ktfmt-0.65.1-with-dependencies.jar \
  https://github.com/Kotlin/ktfmt/releases/download/v0.65.1/ktfmt-0.65.1-with-dependencies.jar \
  97caf2a7f78fe4d129e96b53d6df238d00540c2fc35cb930a86548ebfeb36da1

# One layout, ktfmt's kotlinlang style, as every Kotlin project's. A generated file is the generator's, indented the
# same; Runtime.kt's runtime, which the generator copies, is checked above the line that ends it, and the schema's part
# below that line is the generator's.
written=()
while IFS= read -r file; do
  [[ $(head -n 1 "$file") == "// Code generated "*" DO NOT EDIT." ]] || written+=("$file")
done < <(find src -name '*.kt' -not -path 'src/runtime/*' | sort)
runtime_file=src/runtime/kotlin/app/api/Runtime.kt
runtime_end='// OneRPC writes what is above into every Kotlin file as it is'
end=$(grep -n -F -m 1 "$runtime_end" "$runtime_file" | cut -d: -f1)
[ -n "$end" ] || { echo "kotlin-lint: $runtime_file has no line that starts \"$runtime_end\"" >&2; exit 1; }
split=$(mktemp -d)
trap 'rm -rf "$split"' EXIT
# without the blank lines before that line, which the file keeps one of
printf '%s\n' "$(head -n $((end - 1)) "$runtime_file")" >"$split/Runtime.kt"
tail -n +"$end" "$runtime_file" >"$split/schema"
# the runtime's imports are the schema's part's too, which detekt's UnusedImports reads in the whole file
ktfmt() {
  local jar=$tools/ktfmt-0.65.1-with-dependencies.jar
  java -jar "$jar" --kotlinlang-style "$@" "${written[@]}" &&
    java -jar "$jar" --kotlinlang-style --do-not-remove-unused-imports "$@" "$split/Runtime.kt"
}
case $mode in
  format)
    # one pass can leave a file the next pass changes again
    for _ in 1 2 3 4; do
      if ktfmt --set-exit-if-changed; then
        cat "$split/Runtime.kt" - "$split/schema" <<<"" >"$runtime_file"
        exit 0
      fi
    done
    echo "kotlin-lint: ktfmt still changed a file on its fourth pass" >&2
    exit 1
    ;;
  lint) ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
if ! ktfmt --dry-run --set-exit-if-changed; then
  echo "kotlin-lint: ktfmt would change the files above ($split/Runtime.kt is $runtime_file above its schema's part): scripts/kotlin-lint.sh format rewrites them" >&2
  exit 1
fi

# detekt.yml is every Kotlin project's, kept in the Kotlin style's folder; this project's own rules are detekt-local.yml
shared=$HOME/dotfiles/claude/skills/style/detekt.yml
if ! cmp -s detekt.yml "$shared"; then
  echo "kotlin-lint: integration/kotlin/detekt.yml is not $shared: copy that file over it, and put a rule of this project's own in detekt-local.yml" >&2
  exit 1
fi

detekt_cli=detekt-cli-2.0.0-alpha.8-all.jar
fetch $detekt_cli \
  https://github.com/detekt/detekt/releases/download/v2.0.0-alpha.8/$detekt_cli \
  ccd64e300167dea08270c51b67d5aee0cf1d5f89b1be9f03da8a9dfd4f7dcc4c
kotlin=2.4.10
grep -q "kotlin(\"jvm\") version \"$kotlin\"" build.gradle.kts || {
  echo "kotlin-lint: integration/kotlin/build.gradle.kts builds with no Kotlin $kotlin: give this script its version and the sha256 of its standard library" >&2
  exit 1
}
fetch kotlin-stdlib-$kotlin.jar \
  $maven/org/jetbrains/kotlin/kotlin-stdlib/$kotlin/kotlin-stdlib-$kotlin.jar \
  4ec0293bc3751423b203f1d8493251c57c42e73eb6377a6b8560d0974ff0a6df
serialization=1.11.0
junit=4.13.2
for dependency in "org.jetbrains.kotlinx:kotlinx-serialization-json:$serialization" "junit:junit:$junit"; do
  grep -q "\"$dependency\"" build.gradle.kts || {
    echo "kotlin-lint: integration/kotlin/build.gradle.kts takes no $dependency: give this script its version and the sha256 of its jars" >&2
    exit 1
  }
done
fetch kotlinx-serialization-core-jvm-$serialization.jar \
  $maven/org/jetbrains/kotlinx/kotlinx-serialization-core-jvm/$serialization/kotlinx-serialization-core-jvm-$serialization.jar \
  f4a801c647d4351327cd9e1ac4113e2be9ea37a64ab0abae269c25a52e28f35d
fetch kotlinx-serialization-json-jvm-$serialization.jar \
  $maven/org/jetbrains/kotlinx/kotlinx-serialization-json-jvm/$serialization/kotlinx-serialization-json-jvm-$serialization.jar \
  563a25b4eb5c9128ae9c2479f3d1a5c44dcd176112b91cf03682e906eba5c935
fetch junit-$junit.jar $maven/junit/junit/$junit/junit-$junit.jar \
  8e495b634469d64fb8acfa3495a065cbacc8a0fff55ce1e31007be4c16dc57d3

# The classpath and the JDK give detekt the types its type-resolving rules read (!!, println, a Java platform
# type): without them those rules are silent, with no error.
jdk=$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")
detekt() { # source folder
  java -jar "$tools/$detekt_cli" --input "$1" --analysis-mode full \
    --config detekt.yml:detekt-local.yml --build-upon-default-config \
    --classpath "$tools/kotlin-stdlib-$kotlin.jar:$tools/kotlinx-serialization-core-jvm-$serialization.jar:$tools/kotlinx-serialization-json-jvm-$serialization.jar:$tools/junit-$junit.jar" \
    --jdk-home "$jdk" --jvm-target 21
}
detekt src
plant=$(mktemp -d)
trap 'rm -rf "$split" "$plant"' EXIT
cp -R src "$plant/"
printf 'package app.api\n\ninternal fun lintPlant() {\n    println("plant")\n}\n\nfun lintPlantOfJava() = System.getProperty("plant")\n' \
  >"$plant/src/main/kotlin/app/api/LintPlant.kt"
if detekt "$plant/src" >"$plant/detekt.txt" 2>&1 ||
  ! grep -q 'LintPlant\.kt:4:5 .*\[ForbiddenMethodCall\]' "$plant/detekt.txt" ||
  ! grep -q 'LintPlant\.kt:7:1 .*\[HasPlatformType\]' "$plant/detekt.txt"; then
  cat "$plant/detekt.txt" >&2
  echo "kotlin-lint: detekt did not report the planted println and platform type: its type-resolving rules are silent" >&2
  exit 1
fi
echo "kotlin-lint: ktfmt and detekt clean, a planted println and platform type reported"
