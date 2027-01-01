# Compiles TeesimConfig.java for the app_process mock in mock_env.sh.
# The jar is Android's own org.json, so parsing matches the device.
ORG_JSON_URL="https://repo1.maven.org/maven2/com/vaadin/external/google/android-json/0.0.20131108.vaadin1/android-json-0.0.20131108.vaadin1.jar"
ORG_JSON_SHA256="dfb7bae2f404cfe0b72b4d23944698cb716b7665171812a0a4d0f5926c0fac79"

cache="$REPO_ROOT/tests/.cache"
jar="$cache/android-json.jar"
mkdir -p "$cache/classes"
[ -f "$jar" ] || curl -fsSL "$ORG_JSON_URL" -o "$jar"
echo "$ORG_JSON_SHA256  $jar" | sha256sum -c --quiet
javac -cp "$jar" -d "$cache/classes" \
  "$REPO_ROOT/deps/apk/app/src/main/java/com/dpejoh/specter/TeesimConfig.java"

TEST_JAVA=$(command -v java)
TEST_CLASSPATH="$cache/classes:$jar"
export TEST_JAVA TEST_CLASSPATH
