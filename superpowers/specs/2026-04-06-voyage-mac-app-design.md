# Voyage — Spec 1: Mac 앱 설계

> 1인 개발자용 AI 에이전트 오케스트레이터.  
> Mac 앱은 에이전트 실행 전용 데스크톱 도구.  
> iPhone 앱(Spec 2)은 별도 스펙으로 분리.

---

## 개요

Mac 앱이 Codex App Server / Gemini CLI 에이전트 프로세스를 직접 관리하고,  
CloudKit(iCloud Private DB)을 통해 iPhone 앱과 서버 없이 동기화한다.

**지원 LLM**: Codex (주, App Server 방식), Gemini CLI (보완, BeforeTool Hook 방식)  
**미지원**: Claude Code

---

## 아키텍처

### 레이어 구조

```
┌─────────────────────────────────────┐
│            UI Layer                 │
│  SwiftUI Views                      │
│  에이전트 설정 · 로그 뷰 · 인스트럭션 편집  │
└─────────────┬───────────────────────┘
              │ 프로토콜로만 통신
┌─────────────▼───────────────────────┐
│          Engine Layer  ✦ 핵심        │
│  HeartbeatScheduler                 │
│    └─ AgentActor × N               │
│       ├─ Codex → AppServerClient   │
│       └─ Gemini → ProcessClient    │
│  ApprovalServer  ← Codex 전용      │
│  HookServer      ← Gemini 전용     │
│  SleepWatcher                       │
└─────────────┬───────────────────────┘
              │ 프로토콜로만 통신
┌─────────────▼───────────────────────┐
│         Persistence Layer           │
│  CloudKitStore                      │
│  Agent · Task · Log · Approval · Budget │
└─────────────────────────────────────┘
```

각 레이어는 프로토콜로만 통신한다. 구현체 교체 및 단위 테스트가 가능하다.

### 외부 시스템 연결

**Codex App Server (장기 실행 프로세스)**

- JSON-RPC over stdio (JSONL) 양방향 채널 유지
- `thread/start` → `turn/start` 반복으로 Heartbeat 구현
- Approval: Codex가 JSON-RPC approvalRequest 발송 → ApprovalServer 처리 → allow/deny 응답
- `turn/completed` notification → TokenUsage 추출

**Gemini CLI (보완, 단기 실행)**

- `--output-format stream-json --approval-mode=yolo` 로 spawn
- JSONL 이벤트: `init`, `message`, `tool_use`, `tool_result`, `result`
- Approval: BeforeTool Hook 자동 발화 → `approval.sh` → HookServer → CloudKit → iPhone (결정론적 차단)
- TokenUsage: 마지막 `type: "result"` 이벤트의 `stats` 필드에서 파싱

**CloudKit (iCloud Private DB)**

- iPhone 앱과 CKSubscription으로 자동 동기화
- ApprovalRequest INSERT 시 CKSubscription → iPhone 푸시 자동 발송
- **폴백**: iPhone 앱 포어그라운드 진입 시 pending ApprovalRequest 폴링 (푸시 누락 대비)

---

## 핵심 실행 흐름

```
### Codex (App Server)

AgentActor 초기화
  → ContextBuilder: AGENTS.md 파일 작성 (~/.Voyage/agents/{agentId}/workspace/AGENTS.md)
  → AppServerClient.start()
      codex app-server 프로세스 spawn (장기 실행)
      JSON-RPC stdio 채널 연결

TurnScheduler → AgentActor.startTurn() (Heartbeat 주기마다)
  → ContextBuilder
      ├─ [불변] AGENTS.md (cwd 기반 자동 로드 — turn/start.cwd 지정)
      └─ [가변] 현재 Task + 최근 로그 N건 + 예산 잔액
  → AppServerClient.send(thread/start, {
        model: "gpt-5.1-codex",
        cwd: "~/.Voyage/agents/{agentId}/workspace",
        approvalPolicy: "onRequest"   // thread/start 또는 turn/start에서 설정 가능. 이후 turn 기본값이 됨. turn 레벨에서 per-turn override도 가능. 동작 확인 후 unlessTrusted로 완화.
    })  // 최초 1회

  → AppServerClient.send(turn/start, {
        threadId,
        input: [가변 컨텍스트]
        // approvalPolicy 제거 — thread/start에서 상속
    })
  → JSON-RPC 이벤트 수신 루프:
      outputDelta

        → RedactionFilter → CloudKitStore.appendLog()

      item/commandExecution/requestApproval (server-initiated, id 보존)
      item/fileChange/requestApproval       (server-initiated, id 보존)
        → CloudKit ApprovalRequest INSERT
            { status: pending, triggerKind: commandExecution | fileChange }
        → CKSubscription → iPhone 푸시
        → CKSubscription 변경 감지 대기 (max 24h)
        → iPhone 승인/거절 → CloudKit UPDATE
        → AppServerClient.respond(id, { "decision": "accept" | "decline" })
        // 24h 타임아웃 → { "decision": "decline" }, ApprovalRequest는 pending 유지

      thread/tokenUsage/updated (누적값, cumulative)
        → delta = 현재값 - 직전 저장값
        → AgentActor.lastKnownCumulativeUsage = 현재 누적값
        → CloudKit TokenUsage 덮어쓰기 (최신 누적값)
        → delta로 BudgetPolicy.limitTokens 실시간 평가 → hardStop 시 turn/interrupt

      turn/completed
        // PRIMARY: thread/tokenUsage/updated 마지막 수신값 (공식 문서 명시 필드)
        // OPTIONAL: turn.usage — 공식 문서 미명시, 존재하면 더 정확한 확정값으로 활용
        → if let usage = turn.usage {
              CloudKit TokenUsage UPSERT (확정값, 더 정확함)
          } else if let last = agentActor.lastKnownCumulativeUsage {
              CloudKit TokenUsage UPSERT (thread/tokenUsage/updated 마지막 수신값)
          }
        // 둘 다 없으면 skip (TokenUsage 0인 turn)
        → HeartbeatRunSummary 생성 → CloudKit UPDATE

      account/rateLimits/updated
        // 실제 payload: params.rateLimits.primary.usedPercent / resetsAt
        // secondary는 null일 수 있음 — optional binding 필수
        //   if let sec = params.rateLimits.secondary, sec.usedPercent >= 90 { ... }
        // primary OR secondary 중 하나라도 90% 초과 시 pause
        → primary.usedPercent < 90 (and secondary?.usedPercent < 90): 무시
        → primary.usedPercent ≥ 90 (or secondary?.usedPercent ≥ 90):
            ActivityLog { level: warn, "ChatGPT rate limit 임박 (usedPercent: N%)" }
            CloudKit Agent UPDATE { status: paused, pauseReason: rateLimit }
            // params.rateLimits.primary.resetsAt → AgentSession.rateLimitResetsAt에 저장
            // Mac 앱 foreground 복귀 또는 NSTimer로 resetsAt 도달 감지 시 자동 resume
            // iPhone 알림: "rate limit으로 일시정지, resetsAt 이후 자동 재개"

      collabToolCall (item/started)
        → ActivityLog { level: warn, "Codex 내장 subagent 감지. MVP 미지원, 로그만 기록." }
        // Codex 내장 subagent는 채택하지 않음 (experimental, 승인 게이트 제어 불가)
        // Spec 2에서 Chain of Command(Task 기반 위임 + ApprovalRequest hire)로 대체
        // MVP에서는 감지만 하고 개입하지 않음

SleepWatcher
  // turn/interrupt 전, partial TokenUsage 즉시 저장 (thread/tokenUsage/updated 마지막값)
  3-a. CloudKit TokenUsage INSERT { runId, partial: true, recordedAt: now }
       (마지막 thread/tokenUsage/updated 수신값 없으면 skip)
  → AppServerClient.send(turn/interrupt, { threadId, turnId })  // turnId 필수
  → 5초 대기 → SIGTERM → SIGKILL

---

### Gemini (단기 실행 + BeforeTool Hook)

AgentActor 초기화
  → ContextBuilder
      ├─ [불변] AGENTS.md 파일 작성
      │         (~/.Voyage/agents/{agentId}/workspace/AGENTS.md)
      └─ .gemini/settings.json 생성 (context.fileName + hooks 설정)
  → HookServer 시작 (Mac 앱, Gemini hook 전용 HTTP 엔드포인트)

TurnScheduler → AgentActor.startTurn() (Heartbeat 주기마다)
  → ContextBuilder: 가변 컨텍스트를 -p "{prompt}"로 구성
  → ProcessClient.spawn():
      gemini -p "{prompt}" \
        --output-format stream-json \   // headless mode 공식 지원 플래그
        --approval-mode=yolo \
        --model gemini-2.5-pro
  → JSONL 이벤트 수신 루프:
      message / tool_use / tool_result → RedactionFilter → CloudKitStore.appendLog()
      error (non-fatal)               → ActivityLog { level: warn, redactedPayload: error.message }
                                         // 에이전트 루프는 계속 진행 (fatal 아님)
      result (마지막)                  → TokenUsage 추출 → CloudKit INSERT
                                         → HeartbeatRunSummary 생성 → CloudKit UPDATE

  BeforeTool Hook 발화 (tool 패턴: run_shell_command | write_file | replace)
    → approval.sh 실행
        → POST http://127.0.0.1:{HOOK_PORT}/hook { tool_name, tool_input, agentId }
        → Mac 앱: CloudKit ApprovalRequest INSERT { triggerKind: hook, toolName }
        → CKSubscription → iPhone 푸시
        → CKSubscription 변경 감지 대기 (최대 24h)
        → stdout (allow):  { "decision": "allow" }
        → stdout (deny):   { "decision": "deny", "reason": "사용자가 이 작업을 승인하지 않았습니다. 동일한 작업을 다시 시도하지 마세요." }
        → stdout (timeout):{ "decision": "deny", "reason": "승인 대기 시간(24h)이 초과되었습니다. 동일한 작업을 다시 시도하지 마세요." }
        → HookServer 통신 실패: exit 2 (System Block)
        → Gemini가 결정에 따라 실행 or 차단

  maxTokensPerRun 초과 시 (실시간 모니터링)
    → ProcessClient.terminate() → SIGTERM
    → CloudKit ActivityLog { level: warn, "토큰 상한 초과로 조기 종료" }

SleepWatcher → ProcessClient.terminate() → SIGTERM → SIGKILL
```

---

## 에이전트 실행 모델

### Codex (App Server)

OpenAI가 공식 1급 통합 방식으로 지정한 방식이다.  
로컬 클라이언트가 Codex 바이너리를 장기 실행 자식 프로세스로 유지하고  
JSON-RPC over stdio(JSONL) 채널로 통신한다.

- `AgentActor`가 `AppServerClient`를 소유 (per-agent)
- Swift Actor isolation → 동일 에이전트 중복 turn 실행 구조적 차단
- Approval은 프로토콜 레벨에서 처리 — LLM 신뢰에 의존하지 않음
- Thread 모델로 세션 컨텍스트 지속 — Codex가 이전 turn을 기억

**Codex 인증 초기화 흐름**

```
AppServerClient.start()
  → initialize + initialized handshake
  → account/read (현재 auth 상태 확인)
  → 미인증 시:
      account/login/start { type: "chatgpt" }
      authUrl → Mac 앱 UI에서 브라우저 열기 (사용자 ChatGPT 로그인 유도)
      account/login/completed 수신 대기
  → 인증 확인 후 thread/start 진행
```

ChatGPT Pro/Plus 구독 사용량 소모 방식. API Key 과금 없음.

**codex exec --json 방식을 채택하지 않는 이유**

| 항목             | codex exec --json       | codex app-server          |
| ---------------- | ----------------------- | ------------------------- |
| 에이전트 수명    | 한 번 실행 후 종료      | 장기 실행 프로세스        |
| Approval 처리    | exec 모드에서 즉시 실패 | 프로토콜 레벨 블로킹 지원 |
| 세션 지속성      | --resume으로 제한적     | Thread 개념으로 기본 지원 |
| 이벤트 스트림    | stdout JSONL 단방향     | JSON-RPC 양방향           |
| Swift 클라이언트 | 직접 구현 필요          | OpenAI 공식 지원 확인     |

### Gemini CLI (단기 실행 + BeforeTool Hook)

Heartbeat마다 새 프로세스를 spawn한다. 세션 지속성은 AGENTS.md + 로그 재주입으로 보완한다.  
Approval은 BeforeTool Hook 방식으로 처리 — LLM 신뢰에 의존하지 않음.

- `AgentActor`가 `ProcessClient`를 소유 (per-run)
- `.gemini/settings.json`에 BeforeTool Hook 설정 → 특정 tool 패턴 자동 차단
- `HookServer`는 Mac 앱이 관리하는 경량 HTTP 서버 (Gemini hook 전용)
- `maxTokensPerRun` 실시간 모니터링 → 토큰 과소비 버그 방어
- 인증: ADC (`~/.config/gcloud/` 토큰 자동 참조). `gcloud auth application-default login` 사전 필요
  - `authKind: oauth` → gcloud ADC
  - `authKind: vertexAI` → Vertex AI 서비스 계정 (ADC 경로 동일)

**Gemini 디렉터리 구조**

```
~/.Voyage/agents/{agentId}/
  └─ workspace/                   ← gemini CLI의 cwd
      ├─ AGENTS.md                ← Mac 앱이 managed 콘텐츠로 작성
      └─ .gemini/
          └─ settings.json        ← Mac 앱이 생성 (context + hooks)
```

**settings.json 구조**

```json
{
  "context": { "fileName": ["AGENTS.md"] },
  "hooks": {
    "BeforeTool": [
      {
        "matcher": "run_shell_command|write_file|replace",
        "hooks": [
          {
            "type": "command",
            "name": "Voyage-approval",
            "command": "~/.Voyage/hooks/approval.sh",
            "timeout": 86400000
          }
        ]
      }
    ]
  }
}
```

**approval.sh 역할**  
stdin으로 `{ session_id, tool_name, tool_input }` 수신 →  
`POST http://127.0.0.1:{HOOK_PORT}/hook` (HookServer) →  
Mac 앱이 CloudKit INSERT + iPhone 폴링 →  
stdout으로 `{ "decision": "allow" }` or `{ "decision": "deny" }` 출력

---

## ContextBuilder

두 계층의 컨텍스트를 분리한다.

| 계층     | 내용                                                   | 주입 시점                      |
| -------- | ------------------------------------------------------ | ------------------------------ |
| **불변** | 프로젝트 목표, 기술스택, 운영 규칙                     | AGENTS.md (cwd 기반 자동 로드) |
| **가변** | 현재 Task 목록, 최근 ActivityLog N건, 예산 잔액, runId | 매 `turn/start`마다            |

**불변 컨텍스트 관리 (`AgentInstructionsBundle`)**

- `mode = managed`: Mac 앱 UI에서 직접 편집, CloudKit 저장
- `mode = external`: 로컬 파일 경로 지정, FSEvents로 변경 감지 후 CloudKit 동기화

| LLM    | 불변 컨텍스트 주입 방식                               | 파일 경로                                        |
| ------ | ----------------------------------------------------- | ------------------------------------------------ |
| Codex  | `AGENTS.md` (turn/start.cwd 기반 자동 로드)           | `~/.Voyage/agents/{agentId}/workspace/AGENTS.md` |
| Gemini | `AGENTS.md` + `settings.json` (context.fileName 지정) | 동일 경로                                        |

두 LLM 모두 AGENTS.md 파일 방식으로 통일한다. ContextBuilder의 LLM별 분기가 없다.

**ContextBuilder — 공통 초기화 책임**

에이전트 초기화 시 (또는 managed 콘텐츠 변경 시) 생성/갱신:

```
~/.Voyage/agents/{agentId}/
  └─ workspace/                   ← turn/start.cwd (Codex) / gemini spawn cwd (Gemini)
      ├─ AGENTS.md                ← AgentInstructionsBundle.content로 덮어씀 (공통)
      └─ .gemini/
          └─ settings.json        ← Gemini 전용: context.fileName + BeforeTool hook 설정
```

`settings.json` 구조:

```json
{
  "context": { "fileName": ["AGENTS.md"] },
  "hooks": {
    "BeforeTool": [
      {
        "matcher": "run_shell_command|write_file|replace",
        "hooks": [
          {
            "type": "command",
            "name": "Voyage-approval",
            "command": "~/.Voyage/hooks/approval.sh",
            "timeout": 86400000
          }
        ]
      }
    ]
  }
}
```

`AGENTS.md`와 `settings.json`은 동일한 라이프사이클로 관리된다.  
`external` 모드에서는 `settings.json`만 생성하고 `AGENTS.md`는 지정 경로를 심링크한다.

**Heartbeat 프롬프트 (가변, 매 turn/start)**

```
AGENT_ID={agentId}
RUN_ID={runId}
BUDGET_REMAINING={remainingTokens}

현재 Task:
{taskList}

최근 로그 (최대 20건):
{recentLogs}
```

---

## HookServer (Gemini 전용)

Mac 앱 시작 시 랜덤 포트에 바인딩 (ApprovalServer와 별도 포트).  
`approval.sh`가 유일한 호출자. tool 패턴 매칭 시 Gemini Hook 런타임이 자동 발화한다.

### 엔드포인트

**`POST /hook`**

```json
Request:
{
  "hook_event_name": "BeforeTool",
  "tool_name": "run_shell_command",
  "tool_input": { "command": "rm -rf ..." },
  "session_id": "...",
  "agentId": "...",
  "runId": "...",
  "transcript_path": "..."
}

Response:
// allow
{ "decision": "allow" }

// deny (iPhone 거절)
{ "decision": "deny", "reason": "사용자가 이 작업을 승인하지 않았습니다. 동일한 작업을 다시 시도하지 마세요." }

// deny (타임아웃)
{ "decision": "deny", "reason": "승인 대기 시간(24h)이 초과되었습니다. 동일한 작업을 다시 시도하지 마세요." }
```

- `agentId`, `runId`는 Gemini spawn 시 환경변수로 주입 → `approval.sh`가 request body에 추가
- `reason`은 deny 시 필수. Gemini가 모델에 tool error로 피드백한다

### approval.sh

```bash
INPUT=$(cat)  # stdin: Gemini hook JSON

RESPONSE=$(curl -s -f -X POST "http://127.0.0.1:${VOYAGE_HOOK_PORT}/hook" \
  -H "Content-Type: application/json" \
  -d "$(echo "$INPUT" | jq \
    --arg agentId "$VOYAGE_AGENT_ID" \
    --arg runId "$VOYAGE_RUN_ID" \
    '. + {agentId: $agentId, runId: $runId}')")

# exit 2가 아닌 JSON deny 사용 — reason 메시지를 명확하게 제어.
# exit 2는 stderr를 에이전트에게 그대로 노출하므로 메시지 통제 불가.
# JSON deny 방식으로 reason을 명시하면 에이전트가 재시도를 자제하고
# ActivityLog에도 정확한 사유가 기록됨.
if [ $? -ne 0 ] || [ -z "$RESPONSE" ]; then
  echo '{"decision":"deny","reason":"승인 서버에 연결할 수 없습니다. 동일한 작업을 다시 시도하지 마세요."}'
  exit 0
fi

echo "$RESPONSE"
```

### ProcessExecutor — Gemini 환경변수 주입

```swift
env["VOYAGE_HOOK_PORT"] = String(hookServer.port)
env["VOYAGE_AGENT_ID"]  = agent.id.uuidString
env["VOYAGE_RUN_ID"]    = runId
// 인증: ADC 자동 참조 (gcloud auth application-default login으로 사전 설정)
// GOOGLE_API_KEY 주입 없음 — Gemini CLI가 ~/.config/gcloud/ 토큰 직접 사용
```

### 흐름

```
AgentActor → gemini spawn (ProcessClient)
  → tool 호출 발생 (run_shell_command | write_file | replace)
  → BeforeTool hook 자동 발화
      → approval.sh 실행 (stdin: hook JSON)
          → POST /hook → HookServer
              → CloudKit ApprovalRequest INSERT
                { status: pending, triggerKind: hook, toolName: "run_shell_command" }
              → CKSubscription → iPhone 푸시
              → CKSubscription 변경 감지 대기 (max 24h)
              → HTTP 응답: { "decision": "allow"/"deny" }
          → approval.sh stdout: { "decision": "allow"/"deny" }
      → Gemini Hook 런타임이 결정 적용 (실행 or 차단)
```

**타임아웃**: 24h 초과 → `{ "decision": "deny", "reason": "승인 대기 시간(24h)이 초과되었습니다. 동일한 작업을 다시 시도하지 마세요." }`, ApprovalRequest는 pending 유지

---

## 공통: CKSubscription 폴백

iPhone 앱 포어그라운드 진입 시 `status = pending`인 ApprovalRequest를 쿼리한다.  
CKSubscription 푸시 누락(force-quit, coalescing 등)을 보완한다.

---

## Redaction 파이프라인

모든 로그 채널 수신 시 CloudKit 저장 전에 반드시 통과한다.

```
RedactionFilter.apply(text)
  ├─ API 키 패턴 마스킹  (sk-*, Bearer *, ghp_* 등)
  ├─ 홈 경로 치환        (/Users/{username} → ~)
  └─ Keychain 등록 시크릿 전체 스캔 후 마스킹
```

---

## SleepWatcher

Mac 슬립/종료 시 실행 중인 에이전트를 안전하게 정지한다.

### 감지 이벤트

- `NSWorkspace.didSleepNotification` — 슬립
- `NSApplicationDelegate.applicationWillTerminate` — 앱 종료

### 처리 순서

```
TurnScheduler.pauseAll()
  for each AgentActor (turn 실행 중인 것만):
    1. AgentActor.pause(reason: .system)
    2. [Codex] CloudKit TokenUsage INSERT
         { runId, partial: true, recordedAt: now }
         // thread/tokenUsage/updated 마지막 수신값 사용, 없으면 skip
         // applicationWillTerminate 제한 시간 내 저장 보장
    3. AppServerClient.send(turn/interrupt, { threadId, turnId })
       // AgentActor가 진행 중인 turnId를 보유해야 함
    4. 최대 5초 대기
    5. 미응답 시 process.send(SIGTERM) → SIGKILL
    6. CloudKit Agent UPDATE
         { status: paused, pauseReason: system }
    7. CloudKit Task UPDATE { status: blocked }
    // ActivityLog는 outputDelta 수신 시마다 이미 append되어 있어 별도 처리 불필요

→ CKSubscription → iPhone 푸시
→ 알림 본문: "{에이전트명}이 Mac 슬립으로 일시정지됐습니다. 재개하려면 승인하세요."
```

### 재기동 처리

- `NSWorkspace.didWakeNotification` 수신 시 상태 확인만
- `paused(system)` 에이전트는 자동 Resume 없음
- iPhone 수동 승인 후 Resume
- Resume 시 `AppServerClient.start()` 재연결 후 thread 재개
- `paused(rateLimit)` 에이전트:
  - `rateLimitResetsAt` 도달 시 자동 Resume (iPhone 수동 승인 불필요)
  - Mac 앱 foreground 복귀 시 `rateLimitResetsAt` 경과 여부 확인 후 자동 Resume
  - `rateLimitResetsAt` 전 강제 재개는 iPhone에서 수동 가능 (사용자 판단)

---

## 데이터 모델 (CloudKit Private DB)

### Project

```
id: UUID
name: String
goal: String
stack: String
context: String
createdAt: Date
```

### Agent

```
id: UUID
projectId: Reference(Project)
name: String
llmKind: codex | gemini
heartbeatInterval: Int          // 초 단위
status: active | paused | stopped
pauseReason: manual | budget | system | rateLimit
reportsTo: Reference(Agent)?
authKind: oauth | vertexAI           // Gemini 전용. Codex는 ChatGPT OAuth 고정
lastHeartbeatAt: Date?
```

### BudgetPolicy

```
id: UUID
agentId: Reference(Agent)
windowKind: monthly | lifetime
limitTokens: Int
warnPercent: Int                // 기본값 75
hardStopEnabled: Bool
maxTokensPerRun: Int?           // Gemini 과소비 버그 방어. 단일 Heartbeat 토큰 상한
```

> Agent에 tokenBudget을 인라인으로 두지 않는다.  
> warnPercent와 hardStopEnabled 관리를 위해 별도 엔티티로 분리한다.

### BudgetIncident

```
id: UUID
agentId: Reference(Agent)
policyId: Reference(BudgetPolicy)
thresholdKind: warn | hard_stop
triggeredAt: Date
resolvedAt: Date?
linkedApprovalId: Reference(ApprovalRequest)?
```

### Task

```
id: UUID
projectId: Reference(Project)
assignedAgentId: Reference(Agent)?
title: String
status: backlog | todo | in_progress | blocked | done | cancelled
priority: high | normal | low
executionRunId: String?         // AgentActor가 보유, iPhone 실행 확인용 미러링
executionLockedAt: Date?
requestDepth: Int               // 에이전트 중첩 깊이, 폭발적 증식 감지
parentId: Reference(Task)?
startedAt: Date?
completedAt: Date?
```

### ApprovalRequest

```
id: UUID
agentId: Reference(Agent)
kind: file_write | shell | hire | budget | other
payload: String                 // JSON 직렬화 (원본 request 포함)
status: pending | approved | rejected
triggerKind: commandExecution | fileChange | hook
              // Codex commandExecution: item/commandExecution/requestApproval
              // Codex fileChange:       item/fileChange/requestApproval
              // Gemini hook:            BeforeTool hook 경유
toolName: String?               // Gemini hook 경유 시 원본 tool_name
decidedByKind: user | agent
decidedById: String?
decidedAt: Date?
decisionNote: String?
createdAt: Date
```

### ActivityLog

```
id: UUID
agentId: Reference(Agent)
runId: String
stream: output | system
level: info | warn | error
redactedPayload: String         // Redaction 완료 후 저장
summary: String?                // HeartbeatRunSummary (turn 종료 시 생성)
createdAt: Date
```

### TokenUsage

```
id: UUID
agentId: Reference(Agent)
runId: String
provider: codex | gemini
inputTokens: Int
outputTokens: Int
cachedInputTokens: Int
partial: Bool                   // true: 비정상 종료로 인한 부분 데이터
recordedAt: Date
```

**TokenUsage 수집 방법**

- **Codex**:
  - 실시간 모니터링: `thread/tokenUsage/updated` (누적값, cumulative)
    - delta = 현재값 - 직전 저장값
    - delta로 `BudgetPolicy.limitTokens` 실시간 평가
  - 확정값 저장: `turn/completed` 수신 시 (우선순위 순서)
    1. `turn.usage` 존재: CloudKit TokenUsage UPSERT (확정값, 공식 문서 미명시지만 더 정확)
    2. `thread/tokenUsage/updated` 마지막 수신값 존재: CloudKit TokenUsage UPSERT
    3. 둘 다 없으면 skip (TokenUsage 0인 turn)
    - `AgentActor`가 `lastKnownCumulativeUsage: TokenUsage?` 상태를 보유해야 함
- **Gemini**: 마지막 `type: "result"` JSONL 이벤트의 `stats` 파싱

  ```json
  {
    "type": "result",
    "status": "success",
    "stats": {
      "total_tokens": 1234,
      "input_tokens": 800,
      "output_tokens": 434,
      "duration_ms": 2100,
      "tool_calls": 3
    }
  }
  ```

  CloudKit TokenUsage 필드 매핑:

  ```
  inputTokens       ← stats.input_tokens   (비캐시 입력, optional — 구버전 CLI에서 없을 수 있음)
  outputTokens      ← stats.output_tokens
  cachedInputTokens ← stats.total_tokens - stats.input_tokens - stats.output_tokens
                      // 직접 제공 안 되므로 역산. input_tokens 없으면 0으로 처리
  ```

  BudgetPolicy.limitTokens 평가 기준: `stats.total_tokens`

  파싱 fallback 정책:

  ```swift
  if let stats = resultEvent.stats {
      cloudkit.insertTokenUsage(runId: runId, data: stats, partial: false)
  } else {
      // result 이벤트에 stats 없는 경우 (오류 종료 등)
      cloudkit.insertTokenUsage(runId: runId, partial: true,
          note: "result 이벤트 stats 누락")
      activityLog(level: .warn, "TokenUsage stats 없음, partial 기록")
  }
  ```

### AgentSession

```
id: UUID
agentId: Reference(Agent)
threadId: String                // App Server thread ID
lastTurnAt: Date
lastRunId: String
rateLimitResetsAt: Date?        // account/rateLimits/updated 수신 시 저장
```

### AgentInstructionsBundle

```
id: UUID
agentId: Reference(Agent)
mode: managed | external
content: String                 // managed 모드: Mac 앱이 직접 관리
filePath: String                // external 모드: 로컬 파일 경로, FSEvents 감지
updatedAt: Date
```

> `entryFile` 필드 제거 — `developer_instructions=` 주입 방식으로 파일 경로 불필요

---

## Sandbox 설정

### Codex

```toml
# ~/.codex/config.toml
[sandbox]
network_access = true   # App Server stdio 통신은 네트워크 불필요하나 명시적으로 설정
```

### Gemini

기본 프로파일 `permissive-open` — 네트워크 기본 허용.  
`--approval-mode=yolo` 플래그 사용 시 Gemini 내장 승인 UI 비활성화. 추가 설정 불필요.

---

## 보안 결정 사항

| 항목                 | 결정                                                                                                                                                              |
| -------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Codex 인증           | ChatGPT OAuth 고정. `account/login/start { type: "chatgpt" }` 경유. API Key 없음                                                                                  |
| Gemini 인증          | ADC 고정. `gcloud auth application-default login` 사전 설정. 앱이 토큰 보유 안 함                                                                                 |
| 로그 저장            | Redaction 통과 후 CloudKit 저장                                                                                                                                   |
| Codex 프로세스 통신  | stdio 기반, 외부 네트워크 노출 없음                                                                                                                               |
| HookServer           | 127.0.0.1 바인딩, Gemini approval.sh 전용                                                                                                                         |
| iCloud 동기화        | Private DB 사용, 다른 iCloud 계정 접근 불가                                                                                                                       |
| Codex approvalPolicy | `"onRequest"` 고정 (MVP). `unlessTrusted`는 ~/.codex/config.toml의 trusted 판단 기준에 따라 예상보다 많은 명령이 approval 없이 실행될 수 있음. 동작 확인 후 완화. |

---

## Spec 1 구현 전 결정 사항

구현 착수 전 아래 두 가지를 결정하고 스펙에 반영한다.

### HeartbeatRunSummary 생성 방식

`turn/completed` 시 `ActivityLog.summary`에 저장하는 방식을 결정해야 한다.

**채택: agentMessage 마지막 500자 자르기**

- `turn/completed` 수신 시 해당 turn의 `outputDelta` 누적 버퍼에서 마지막 500자를 잘라 `ActivityLog.summary`에 저장
- 추가 LLM turn 불필요 — 토큰 소비 없음, 구현 단순

LLM 요약 turn을 추가하면 summary 품질은 높아지지만 토큰이 추가 소비되고 turn 흐름이 복잡해진다. MVP에서는 단순 방식으로 시작하고, 필요 시 LLM 요약으로 전환한다.

### AgentSession.threadId 재연결 정책

Mac 앱 재시작 후 Resume 시 기존 `threadId`로 연결을 재개할지, 새 thread를 시작할지 결정해야 한다.

**채택: thread/read 존재 확인 후 분기**

```
AppServerClient.start() 시:
  → thread/read { threadId: AgentSession.threadId }
      ├─ 성공 (thread 메모리에 있음):
      │     AppServerClient.send(thread/resume, { threadId })
      │     // 이전 컨텍스트 이어서 진행
      └─ 실패 / 없음:
            AppServerClient.send(thread/start, { ... })
            AgentSession.threadId = 새 threadId로 갱신
            // 새 thread로 재시작
```

Codex App Server는 프로세스 재시작 시 thread 메모리를 유지하지 않을 수 있으므로 `thread/read` 확인이 필수다.

---

## Spec 2 선행 검토 항목

> Spec 2(iPhone 앱) 설계 시작 전에 반드시 숙지해야 할 항목

### 에이전트 계층 관리: Chain of Command 채택 (결정 완료)

**결정: Voyage가 직접 AgentActor 계층을 관리한다. Codex 내장 subagent는 사용하지 않는다.**

Codex App Server에는 내장 multi-agent 기능이 존재하나 채택하지 않는다:

- `sourceKinds`: `subAgent`, `subAgentReview`, `subAgentCompact`, `subAgentThreadSpawn`, `subAgentOther`
- `collabToolCall` item type: `{ tool, senderThreadId, receiverThreadId?, newThreadId?, prompt?, agentStatus? }`

**미채택 이유**:

- Codex 내장 subagent는 현재 **experimental 기능**으로 프로덕션 사용 부적합
- Voyage가 각 하위 에이전트의 `requestApproval`을 CloudKit INSERT로 가로채는 구조가 없음 → 승인 게이트 철학과 충돌
- `thread/tokenUsage/updated`는 전체 누적값만 제공 → 에이전트별 BudgetPolicy 독립 적용 불가
- `collabToolCall` 감지 후 개입할 API가 없어 Voyage의 정책 제어가 undefined behavior를 만듦

**Spec 2에서 구현할 Chain of Command 설계 방향**:

1. **위임 단위: Task 레코드**
   - 상위 에이전트가 CloudKit에 Task를 생성 (`assignedAgentId = 하위 에이전트 ID`)
   - 하위 에이전트의 HeartbeatScheduler가 자신에게 할당된 Task를 감지하여 실행
   - 별도 메시지 채널 불필요 — 기존 Task 모델 활용

2. **spawn 트리거: Voyage 정책 기반 (iPhone 승인 필수)**
   - 에이전트가 하위 에이전트 생성을 요청할 때 `ApprovalRequest(kind: hire)` 발행
   - iPhone 승인 후 Voyage가 AgentActor를 spawn
   - 에이전트가 자율적으로 spawn하는 것은 허용하지 않음 — requestDepth 추적과 BudgetPolicy 적용이 불가능해짐

3. **requestDepth 제한**
   - `Task.requestDepth`로 중첩 깊이 추적
   - 기본 최대 깊이: 3 (폭발적 증식 방어)
   - `Agent.reportsTo`로 계층 구조 CloudKit에 기록 → iPhone에서 전체 트리 시각화 가능

4. **BudgetPolicy: 에이전트별 독립 적용**
   - 각 AgentActor는 독립적인 BudgetPolicy를 가짐
   - 하위 에이전트의 토큰 소비는 상위 에이전트 예산에 포함되지 않음 (독립 계산)
   - 단, 프로젝트 전체 예산은 별도 집계 로직으로 관리 (Spec 2에서 설계)

**Codex collabToolCall 처리 (MVP 현행 유지)**:

- MVP에서는 `collabToolCall` 수신 시 ActivityLog 경고만 기록하고 개입하지 않음
- Spec 2 구현 시 위 방향으로 대체

### Spec 2 착수 전 결정 필요 항목

#### ① 하위 에이전트 컨텍스트 상속 방식

하위 에이전트가 시작될 때 어떤 컨텍스트를 받을지 결정해야 한다.

**선택지**:

- **A. 독립 번들**: 상위 에이전트와 완전히 별개의 `AgentInstructionsBundle`을 가짐. 각 에이전트가 독립적으로 인스트럭션 관리.
- **B. Task 설명만 상속**: 상위 에이전트의 AGENTS.md는 공유하지 않고, 위임된 Task 레코드의 `title/description`만 Heartbeat 프롬프트에 포함.

**Spec 2 시작 전 결정 필요** — 데이터 모델(`AgentInstructionsBundle`) 및 ContextBuilder 설계에 영향.

#### ② 프로젝트 전체 예산 집계 방식

현재 BudgetPolicy는 에이전트별 독립 적용이다. 프로젝트 전체 소비량을 집계하려면 별도 설계가 필요하다.

**검토 필요**:

- `Project`-level `BudgetPolicy` 엔티티 추가 여부
- 집계 방식: Mac 앱 클라이언트에서 `TokenUsage` 합산 vs CloudKit에 집계 레코드 유지
- 프로젝트 예산 초과 시 전체 에이전트 pause 정책

**Spec 2 시작 전 결정 필요** — `Project` 데이터 모델 확장 여부에 영향.

#### ③ iPhone 에이전트 트리 시각화 데이터 접근 패턴

CloudKit은 재귀 쿼리를 지원하지 않는다. `Agent.reportsTo` 계층을 iPhone에서 시각화하려면 클라이언트 측 재구성이 필요하다.

**검토 필요**:

- 전체 Agent 레코드를 한 번에 fetch 후 클라이언트에서 트리 재구성
- 최대 depth 3 제한이 있으므로 depth별 쿼리 3회로 처리 가능
- CKSubscription 변경 감지 시 트리 전체 재fetch vs 변경된 노드만 갱신

**Spec 2 시작 전 결정 필요** — iPhone 앱 CloudKit 쿼리 전략에 영향.

---

## MVP 범위 (Phase 1)

**포함**

- 에이전트 생성 · 설정 (llmKind, heartbeatInterval, BudgetPolicy)
- AgentActor + AppServerClient (Codex App Server, 장기 실행)
- AgentActor + ProcessClient (Gemini, 단기 실행 + BeforeTool Hook)
- TurnScheduler (Heartbeat 주기마다 turn/start 관리)
- ContextBuilder (Codex: AGENTS.md / Gemini: AGENTS.md + settings.json)
- Approval 처리 (Codex: JSON-RPC / Gemini: HookServer → CloudKit → CKSubscription 폴백)
- LogStreamer (Codex: JSON-RPC outputDelta / Gemini: stream-json JSONL) + Redaction
- maxTokensPerRun 실시간 모니터링 (Gemini 토큰 과소비 방어)
- SleepWatcher (Graceful Shutdown + iPhone 수동 Resume)
- CloudKit 스키마 전체 구현
- HeartbeatRunSummary 자동 생성 (turn/completed 시)

**제외 (Spec 2 — iPhone 앱)**

- 푸시 알림 수신 · 승인 UI
- Pause / Resume 조작
- Chain of Command 위임 (설계 방향 결정 완료 → Spec 2에서 구현)
- TokenUsage 대시보드
- Feedback (👍/👎)

---

## 생략 항목

| 항목                                      | 이유                                                                                        |
| ----------------------------------------- | ------------------------------------------------------------------------------------------- |
| ApprovalServer (로컬 HTTP)                | Codex는 JSON-RPC server-initiated request로 프로토콜 레벨 처리 — 별도 HTTP 서버 불필요      |
| AGENTS.md 파일시스템 관리                 | cwd 기반 자동 로드로 충분                                                                   |
| LaunchAgent 데몬                          | MVP 과함, Mac 앱 종료 시 에이전트 중단으로 충분                                             |
| 자동 Resume                               | 승인 게이트 철학과 충돌                                                                     |
| Claude Code 지원                          | Codex/Gemini로 충분                                                                         |
| Plugin RPC                                | 1인 개발, 오버엔지니어링                                                                    |
| Export/Import                             | CloudKit 자동 동기화로 불필요                                                               |
| turn/diff/updated, turn/plan/updated      | MVP에서 수신 무시. 로그 뷰 UI 추가 시 재검토                                                |
| Codex 내장 subagent (collabToolCall 활용) | Experimental 기능. Voyage의 승인 게이트 및 BudgetPolicy 적용 불가. Chain of Command로 대체. |
| ActivityLog TTL 정책                      | MVP 미구현. 장기 운영 시 에이전트당 최근 1,000건 또는 30일 TTL 검토 예정.                   |

---

## 알려진 제약

### GEMINI.md 전역 context 충돌

Gemini CLI는 context를 다음 계층 순으로 로드한다:

1. `~/.gemini/GEMINI.md` (전역 — 항상 로드)
2. workspace `GEMINI.md` (cwd 기반)
3. JIT context (tool 접근 디렉터리)

`settings.json`에서 `context.fileName: ["AGENTS.md"]`만 지정해도  
`~/.gemini/GEMINI.md`는 여전히 로드된다. 사용자의 개인 전역 설정이  
에이전트 인스트럭션을 오염시킬 수 있다.

**권장 조치**:

- Mac 앱 초기화 시 `~/.gemini/GEMINI.md` 존재 여부 감지 → 경고 표시
  > "전역 GEMINI.md가 감지됐습니다. 에이전트 인스트럭션에 영향을 줄 수 있습니다."
- Voyage 전용 Mac에서 운영하거나 해당 파일을 비워두는 것을 권장

---

## Approval 단독 테스트 인프라

Approval 루프가 iPhone 앱에 의존적이라 Mac 앱 Phase 1 단독 개발 중 전체 흐름 테스트가 불가능한 문제를 해결한다.

### 방법 A: Mac 앱 Debug 메뉴 (개발 빌드 전용, Codex 테스트)

```
Debug 메뉴
  ├─ "Simulate Approval Request" → CloudKit에 pending ApprovalRequest INSERT
  ├─ "Auto-approve next"        → 다음 pending을 자동으로 approved UPDATE
  └─ "Auto-approve all" 토글   → 모든 pending을 즉시 approved로 UPDATE
```

Codex `item/commandExecution/requestApproval` 흐름 테스트에 적합.

### 방법 B: approval_mock.sh (Gemini hook 테스트용)

```bash
# ~/.Voyage/hooks/approval_mock.sh
#!/bin/bash
INPUT=$(cat)
TOOL=$(echo "$INPUT" | jq -r '.tool_name')
echo "Mock approval for: $TOOL" >&2
echo '{"decision": "allow"}'
```

```swift
// ContextBuilder — settings.json 생성 시 분기
// VOYAGE_APPROVAL_MOCK이 설정되어 있으면 command 경로만 교체
let approvalCommand = ProcessInfo.processInfo.environment["VOYAGE_APPROVAL_MOCK"] != nil
    ? "~/.Voyage/hooks/approval_mock.sh"
    : "~/.Voyage/hooks/approval.sh"

// settings.json hooks.BeforeTool.command에 approvalCommand 삽입
// approval.sh 내부 및 ProcessExecutor는 수정 불필요
```

### 권장 조합

| 테스트 대상                 | 방법                   |
| --------------------------- | ---------------------- |
| Codex approval 흐름         | 방법 A (Debug 메뉴)    |
| Gemini hook 흐름            | 방법 B (mock 스크립트) |
| CloudKit INSERT/UPDATE 통합 | 두 방법 모두 활성화    |

---

## 온보딩 초기 설정 체크리스트

Mac 앱 최초 실행 전 사용자가 완료해야 하는 항목. Mac 앱이 시작 시 이 항목들을 확인하고 미완료 시 안내한다.

| 항목                                    | 확인 방법                                                         | 미완료 시 동작                                                 |
| --------------------------------------- | ----------------------------------------------------------------- | -------------------------------------------------------------- |
| Codex 인증                              | `account/read` 응답 확인                                          | `account/login/start` 흐름으로 유도                            |
| Gemini ADC 설정                         | `~/.config/gcloud/application_default_credentials.json` 존재 여부 | 경고 표시: "`gcloud auth application-default login` 실행 필요" |
| `jq` 설치                               | `which jq`                                                        | 경고 표시: "`brew install jq` 실행 필요" (approval.sh 의존성)  |
| `~/.Voyage/hooks/` 디렉터리 및 스크립트 | 파일 존재 여부                                                    | Mac 앱이 자동 생성                                             |

---

## 에러 처리 및 복구 정책

### Codex App Server 비정상 종료

```
AppServerClient: 프로세스 종료 감지 (exitCode ≠ 0 또는 stdin EOF)
  → CloudKit ActivityLog { level: error, "Codex App Server 비정상 종료 (exitCode: N)" }
  → CloudKit Agent UPDATE { status: paused, pauseReason: system }
  → 자동 재시작 없음 — iPhone 수동 Resume 후 재연결
  // 재연결 시 thread/read → thread/resume or thread/start 분기 (재연결 정책 참고)
```

### CloudKit 쓰기 실패

```
CloudKitStore.write() 실패 시:
  → 인-메모리 큐에 실패 레코드 보관 (최대 100건)
  → CKAccountStatus 변경 감지 시 (또는 네트워크 복구 시) 큐 재시도
  → 100건 초과: 가장 오래된 레코드부터 드롭, ActivityLog에 드롭 사실 기록
  → TokenUsage 쓰기 실패는 재시도 3회 후에도 실패 시 에이전트 pause
    (예산 추적 불가 상태에서 계속 실행하는 것이 더 위험함)
```

### HookServer 응답 불가

approval.sh의 JSON deny 방식으로 처리 (approval.sh 섹션 참고). 에이전트 루프는 계속되며 해당 tool 호출만 거절된다.

---

## 동시 실행 에이전트 수 상한

`HeartbeatScheduler`가 관리하는 `AgentActor` 수에 상한을 둔다.

**MVP 상한: 5**

| 항목           | 값                                      | 근거                                              |
| -------------- | --------------------------------------- | ------------------------------------------------- |
| 동시 실행 상한 | 5                                       | Mac 메모리 및 ChatGPT/Gemini rate limit 여유 확보 |
| 상한 초과 시   | 신규 에이전트 start 거절, UI 경고 표시  |                                                   |
| 설정 가능 여부 | 고정값 (MVP). 향후 Mac 사양별 조정 검토 |                                                   |

Codex App Server는 각 에이전트당 장기 실행 프로세스를 유지하므로, 에이전트 수 증가 시 메모리·파일 디스크립터 소비가 선형으로 증가한다. 5 이상은 1인 개발 용도에서 불필요하며 rate limit 소진 위험이 있다.
