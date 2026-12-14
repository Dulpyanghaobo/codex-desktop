#!/bin/bash
# Inspect the locally installed App Server only. No session, account lookup or model usage.
set -euo pipefail
cd "$(dirname "$0")/.."
cli="$(command -v codex || true)"
if [[ -x /opt/homebrew/bin/codex ]]; then cli=/opt/homebrew/bin/codex; fi
if [[ $# -gt 0 ]]; then cli="$1"; fi
if [[ -z "$cli" || ! -x "$cli" ]]; then
    echo "请传入本机 Codex 可执行文件的路径" >&2
    exit 64
fi
dir="$(mktemp -d -t somnis-schema)"
trap 'rm -rf "$dir"' EXIT
"$cli" --version
"$cli" app-server generate-json-schema --experimental --out "$dir"
/usr/bin/python3 - "$dir" <<'PY'
import json, sys
from pathlib import Path

root = Path(sys.argv[1])
errors = []

def read(name):
    path = root / (name + '.json')
    if not path.is_file():
        errors.append("Missing schema " + name)
        return {}
    return json.loads(path.read_text())

def check(name, expected, actual):
    missing = sorted(set(expected.split()) - set(actual))
    if missing:
        errors.append(name + " missing " + ", ".join(missing))
    return len(expected.split())

messages = {
    "ClientRequest": """initialize account/read model/list thread/list thread/start thread/resume
        thread/turns/list thread/name/set thread/settings/update thread/goal/get thread/goal/set
        thread/goal/clear turn/start turn/interrupt skills/list mcpServerStatus/list config/mcpServer/reload""",
    "ClientNotification": "initialized",
    "ServerRequest": """item/commandExecution/requestApproval item/fileChange/requestApproval
        item/permissions/requestApproval item/tool/requestUserInput mcpServer/elicitation/request
        execCommandApproval applyPatchApproval""",
    "ServerNotification": """error turn/started turn/completed turn/diff/updated turn/plan/updated
        item/started item/completed item/agentMessage/delta item/plan/delta item/commandExecution/outputDelta
        item/fileChange/outputDelta item/fileChange/patchUpdated item/mcpToolCall/progress
        serverRequest/resolved thread/name/updated thread/goal/updated thread/goal/cleared
        thread/tokenUsage/updated model/rerouted"""
}
count = 0
for name, methods in messages.items():
    options = read(name).get('oneOf', [])
    count += check(name, methods, [m for item in options for m in item['properties']['method']['enum']])

access = "approvalPolicy approvalsReviewer permissions model "
start = access + "cwd runtimeWorkspaceRoots config "
result = "thread cwd runtimeWorkspaceRoots approvalPolicy approvalsReviewer activePermissionProfile sandbox"
fields = {
    "v1/InitializeParams": "capabilities clientInfo",
    "v2/GetAccountParams": "refreshToken",
    "v2/ModelListParams": "limit includeHidden cursor",
    "v2/ThreadStartParams": start + "ephemeral",
    "v2/ThreadResumeParams": start + "threadId excludeTurns",
    "v2/ThreadStartResponse": result,
    "v2/ThreadResumeResponse": result,
    "v2/ThreadListParams": "currentAccountOnly cwd includedThreadIds limit cursor sortKey sortDirection sourceKinds",
    "v2/ThreadTurnsListParams": "threadId cursor itemsView limit sortDirection",
    "v2/ThreadSetNameParams": "threadId name",
    "v2/TurnStartParams": access + "threadId effort input",
    "v2/TurnInterruptParams": "threadId turnId",
    "v2/ThreadSettingsUpdateParams": access + "threadId effort",
    "v2/ThreadGoalSetParams": "threadId origin objective status tokenBudget",
    "v2/ThreadTokenUsageUpdatedNotification": "threadId turnId tokenUsage",
    "v2/ModelReroutedNotification": "threadId turnId toModel fromModel",
    "v2/SkillsListParams": "cwds forceReload",
    "v2/ListMcpServerStatusParams": "threadId limit detail cursor",
    "CommandExecutionRequestApprovalParams": "threadId turnId itemId command cwd availableDecisions kind additionalPermissions",
    "FileChangeRequestApprovalParams": "threadId turnId itemId grantRoot",
}
checked = sum(check(name, keys, read(name).get('properties', {})) for name, keys in fields.items())
caps = read("v1/InitializeParams").get("definitions", {}).get("InitializeCapabilities", {})
checked += check("InitializeCapabilities", "experimentalApi requiredHumanApproval requestAttestation explicitGatewayOauth",
                 caps.get("properties", {}))
if errors:
    sys.exit('\n'.join(errors))
print(f"Verified {count} methods and {checked} field names against the installed App Server schema.")
PY
