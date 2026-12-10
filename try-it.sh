#!/usr/bin/env bash
# A runnable walk through the SHL Diagnostics API. It makes five calls and explains each one.
#
#   SHL_URL=https://api.squarehammerlabs.com SHL_TOKEN=<your token> ./try-it.sh
#
# It needs curl. It uses python3 to make the output readable, but works without it.
#
# The script stops with a non-zero exit code when a step fails. Step 4 is meant to fail with a
# 422, so there the script expects a 422 and stops on any other answer.
set -uo pipefail

: "${SHL_URL:?set SHL_URL to the endpoint that SHL sent you}"
: "${SHL_TOKEN:?set SHL_TOKEN to the token that SHL sent you}"

EXAMPLES="${SHL_EXAMPLES:-https://docs.squarehammerlabs.com/examples}"
AUTH="Authorization: Bearer $SHL_TOKEN"
JSON="content-type: application/json"

say()  { printf '\n\033[1m%s\033[0m\n' "$*"; }
note() { printf '   %s\n' "$*"; }
pretty() { python3 -m json.tool 2>/dev/null || cat; }
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

# call <curl arguments>: run curl, then set $status (the HTTP code, or 000 if curl got no answer)
# and $body (the response). It never exits the script.
call() {
  local out
  out=$(curl -s -w '\n%{http_code}' "$@")
  status="${out##*$'\n'}"
  body="${out%$'\n'*}"
  [ "$out" = "$status" ] && body=""
  return 0
}

# stop <step> <what happened>: print the response and the reason, then exit with code 1.
stop() {
  printf '\n\033[1mStopped at step %s.\033[0m\n' "$1"
  note "$2"
  [ -n "${body:-}" ] && { note "The service answered:"; printf '%s' "$body" | pretty; }
  note "Questions: bradford@squarehammerlabs.com"
  exit 1
}

# --- 1. is the service there ----------------------------------------------------------------------
say "1. Is the service available?"
note "GET /health is open. It needs no token."
call "$SHL_URL/health"
[ "$status" = "200" ] || stop 1 "GET $SHL_URL/health returned HTTP $status. Check SHL_URL and that the service is running."
printf '%s' "$body" | pretty

# --- 2. does the token work -----------------------------------------------------------------------
say "2. Does your token work?"
note "A good answer from /health proves nothing about your token. Call a /v1 route to test it."
status=$(code -H "$AUTH" "$SHL_URL/v1/runs?limit=1")
case "$status" in
  200) note "200 — your token works." ;;
  401|403) stop 2 "HTTP $status. The service refused your token. Check SHL_TOKEN, then write to us." ;;
  *) stop 2 "HTTP $status is unexpected. Write to bradford@squarehammerlabs.com with this number." ;;
esac

# --- 3. diagnose the minimal example ---------------------------------------------------------------
say "3. Diagnose a failure"
note "Downloading the minimal telemetry example: $EXAMPLES/record.min.json"
record=$(curl -sf "$EXAMPLES/record.min.json") || {
  note "Could not download the example from $EXAMPLES. Check your network."
  note "Or save record.min.json beside this script, and set:"
  note "  SHL_EXAMPLES=file://\$PWD"
  exit 1
}
note "Sending it to POST /v1/diagnose ..."
call "$SHL_URL/v1/diagnose" -H "$AUTH" -H "$JSON" \
  -d "{\"record\": $record, \"task_spec\": \"Lift the box off the table.\"}"
response="$body"
if [ "$status" = "503" ]; then
  stop 3 "HTTP 503. The service could not reach its model. Most often it has no LLM key. Send your own with \"vlm_model\": {\"provider\", \"model\", \"api_key\"}, or ask SHL to check the service."
elif [ "$status" != "200" ]; then
  stop 3 "POST /v1/diagnose returned HTTP $status."
fi
echo "$response" | pretty

rid=$(printf '%s' "$response" | python3 -c \
  'import json,sys; print(json.load(sys.stdin).get("response_id",""))' 2>/dev/null || true)
action=$(printf '%s' "$response" | python3 -c \
  'import json,sys; print(json.load(sys.stdin).get("diagnosis",{}).get("action",""))' 2>/dev/null || true)

note ""
note "Read 'action' before you change any code:"
note "  code / replan       — you can correct this in software."
note "  hardware / environment — you cannot. Stop and tell a person."
[ -n "$action" ] && note "This diagnosis says: $action"

# --- 4. what a mistake looks like -------------------------------------------------------------------
say "4. What a mistake looks like"
note "Sending tool_xyz rows with two values instead of three."
note "The service answers 422 and names the field. It does not guess."
call "$SHL_URL/v1/diagnose" -H "$AUTH" -H "$JSON" \
  -d '{"record": {"t": [0.0, 0.02], "tool_xyz": [[0.4, 0.0], [0.4, 0.0]]}}'
[ "$status" = "422" ] || stop 4 "Expected HTTP 422 for the bad record, and got HTTP $status."
printf '%s' "$body" | pretty

# --- 5. report what happened -------------------------------------------------------------------------
say "5. Report what happened"
if [ -z "$rid" ]; then
  note "No response_id from step 3, so this step is skipped."
else
  note "Sending the response_id and the outcome. Nothing else — the service already has the rest."
  call "$SHL_URL/v1/lessons" -H "$AUTH" -H "$JSON" \
    -d "{\"response_id\": \"$rid\", \"outcome\": \"SOLVED\", \"solved_at\": 1}"
  case "$status" in 2??) printf '%s' "$body" | pretty ;; *) stop 5 "POST /v1/lessons returned HTTP $status." ;; esac
  note ""
  note "Report every outcome, including THRASH. A fix that did not work is as useful"
  note "as one that did: the next agent is told not to try it."
fi

say "Done."
note "Full reference: https://docs.squarehammerlabs.com"
note "Questions: bradford@squarehammerlabs.com"
