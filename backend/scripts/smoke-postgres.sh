#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
jar=${1:-target/training-api-0.1.0.jar}
pg_port=${SMOKE_POSTGRES_PORT:-55432}
http_port=${SMOKE_HTTP_PORT:-18080}
api="http://127.0.0.1:${http_port}/api"
token=training-smoke-token

[[ -f "$jar" ]] || { echo "Missing $jar; run mvn clean verify first." >&2; exit 1; }
if curl --noproxy 127.0.0.1 --silent --max-time 2 "$api/health" >/dev/null; then
    echo "Port $http_port is already serving HTTP; set SMOKE_HTTP_PORT." >&2
    exit 1
fi

tmp="$(mktemp -d)"
pid=
cleanup() {
    local status=$?
    if [[ -n "$pid" ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    if (( status != 0 )) && [[ -f "$tmp/backend.log" ]]; then
        cat "$tmp/backend.log" >&2
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Dedicated loopback database and synthetic credentials only. Do not use a real database.
DATABASE_URL="jdbc:postgresql://127.0.0.1:${pg_port}/training_smoke" \
DATABASE_USERNAME=training_smoke DATABASE_PASSWORD=training-smoke-password \
APP_API_TOKEN="$token" WGER_INTEGRATION_ENABLED=false PORT="$http_port" \
java -jar "$jar" --spring.profiles.active=prod --server.address=127.0.0.1 >"$tmp/backend.log" 2>&1 &
pid=$!

ready=false
for (( attempt = 0; attempt < 60; attempt++ )); do
    kill -0 "$pid" 2>/dev/null || break
    if curl --noproxy 127.0.0.1 --fail --silent --max-time 1 "$api/health" |
        jq -e '.status == "UP" and .database == "UP"' >/dev/null; then
        ready=true
        break
    fi
    sleep 1
done
[[ "$ready" == true ]] || { echo "Production backend did not become healthy." >&2; exit 1; }
echo "Production backend and PostgreSQL are healthy."

request() {
    local expected="$1" method="$2" path="$3"
    shift 3
    local actual
    actual="$(curl --noproxy 127.0.0.1 --silent --show-error --max-time 10 --output "$tmp/response.json" \
        --write-out '%{http_code}' --request "$method" "$api$path" "$@")" || return 1
    if [[ "$actual" != "$expected" ]]; then
        echo "$method $path: expected HTTP $expected, got $actual" >&2
        cat "$tmp/response.json" >&2
        return 1
    fi
    cat "$tmp/response.json"
}

auth=(-H "Authorization: Bearer $token")
json=(-H 'Content-Type: application/json')
request 401 GET /training-plans >/dev/null
# Fail before writing if the designated smoke database is not empty.
request 200 GET /training-plans "${auth[@]}" | jq -e '. == []' >/dev/null

exercise="$(request 201 POST /exercise-library "${auth[@]}" "${json[@]}" --data '{
    "name":"Synthetic CI squat", "primaryMuscleGroup":"Legs", "equipment":"Barbell", "category":"STRENGTH",
    "difficulty":"Beginner", "unilateral":false, "timed":false
}')"
exercise_id="$(jq -er '.id | select(type == "number" and . > 0)' <<<"$exercise")"

plan="$(request 201 POST /training-plans "${auth[@]}" "${json[@]}" --data '{
    "name":"Synthetic CI training plan", "description":"PostgreSQL smoke fixture", "category":"Strength", "difficulty":"Beginner"
}')"
plan_id="$(jq -er '.id | select(type == "number" and . > 0)' <<<"$plan")"
day_id="$(jq -er '.days[] | select(.weekday == "MONDAY") | .id' <<<"$plan")"

request 201 POST "/training-plans/$plan_id/days/$day_id/exercises" "${auth[@]}" "${json[@]}" \
    --data "$(jq -n --argjson id "$exercise_id" '{
        exerciseDefinitionId:$id, sets:3, minReps:8, maxReps:12, restSeconds:90, setType:"NORMAL"
    }')" >/dev/null

request 200 GET "/training-plans/$plan_id" "${auth[@]}" |
    jq -e --argjson planId "$plan_id" --argjson exerciseId "$exercise_id" '
        .id == $planId and .name == "Synthetic CI training plan" and (.days | length) == 7 and
        any(.days[]; .weekday == "MONDAY" and
            any(.exercises[]; .exercise.id == $exerciseId and .sets == 3 and
                .minReps == 8 and .maxReps == 12 and .restSeconds == 90))
    ' >/dev/null
echo "PostgreSQL smoke passed: production auth, exercise and weekly plan writes, and persisted plan read."
