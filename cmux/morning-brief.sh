#!/usr/bin/env bash
# 하루 첫 cmux 진입(window.keyed) 때 데스크(오케스트레이터) 세션을 새로 띄운다.
# 역할은 지시문이 아니라 에이전트 정의로 준다: `sib spawn --agent orch` → `claude --agent orch` (orch-agent.md).
# 데스크는 항상 하나만 둔다: 새로 띄우기 전에 이전 데스크를 닫는다. 데스크의 상태는 대화가 아니라
# 데스크 문서에 있으므로 닫아도 잃는 것이 없다(대화는 `claude --resume` 로 되살릴 수 있다).
# 닫지 않으려면 MORNING_BRIEF_KEEP_OLD=1.
# cmux 는 계속 켜 두므로 "앱 시작"이 아니라 "그날 처음 창에 들어온 순간"이 기준.
# 05시 이전은 전날로 친다. 강제 실행: morning-brief.sh --force
set -euo pipefail
PATH=/Applications/cmux.app/Contents/Resources/bin:/opt/homebrew/bin:/usr/bin:/bin
STAMP="$HOME/.cache/cmux/morning-brief.date"
PROMPT="$HOME/.config/cmux/morning-brief.md"
MOD="$HOME/.config/cmux/brief-mod"   # /go /ping /done /today: 모델 턴 없이 pane 이동
# 데스크가 뜨는 폴더는 이 기기 전용 설정(~/.config/cmux/local.env 의 BRIEF_DESK_DIR, 레포 밖)에서 읽는다.
[ -f "$HOME/.config/cmux/local.env" ] && . "$HOME/.config/cmux/local.env"
BRIEF_CWD="${MORNING_BRIEF_CWD:-${BRIEF_DESK_DIR:-$HOME/.local/share/cmux/desk}}"
mkdir -p "$BRIEF_CWD"
# --handover: `brief handover` 가 부른다. 하루 첫 진입이 아니라 데스크 교대다: 날짜 도장·교훈 기록·
# 확장 실행을 건너뛰고, 이전 데스크를 닫은 뒤 인계용 첫 글(handover-brief.md, 이 스크립트 옆)로 새 데스크를 띄운다.
# 아침 브리핑에서 키운 컨텍스트나 식은 캐시를 이어 쓰지 않으려는 것이다(데스크의 상태는 데스크 문서에 있다).
HANDOVER=0
if [ "${1:-}" = "--handover" ]; then
  HANDOVER=1
  self="$0"
  while [ -L "$self" ]; do  # ~/.config/cmux 의 symlink 를 따라 레포 안의 형제 파일을 찾는다
    link=$(readlink "$self")
    case "$link" in /*) self="$link" ;; *) self="$(dirname "$self")/$link" ;; esac
  done
  PROMPT="${MORNING_BRIEF_HANDOVER_PROMPT:-$(cd "$(dirname "$self")" && pwd)/handover-brief.md}"
fi
# 이 기기에서 끄려면 local.env 에 MORNING_BRIEF=0.
[ "$HANDOVER" = 0 ] && [ "${MORNING_BRIEF:-1}" = "0" ] && [ "${1:-}" != "--force" ] && exit 0

today=$(date -v-5H +%F 2>/dev/null || date -d "-5 hours" +%F)  # BSD, then GNU (CI)
if [ "$HANDOVER" = 0 ] && [ "${1:-}" != "--force" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$today" ]; then
  exit 0
fi
mkdir -p "$(dirname "$STAMP")"
[ "$HANDOVER" = 0 ] && echo "$today" > "$STAMP"   # 띄우기 전에 찍어 중복 실행을 막는다

# orch 가 어제 고친 교훈·글쓰기 규칙을 로컬 전용 기록에 남긴다(remote 없음. 변경 이력을 보기 위한 것).
if [ "$HANDOVER" = 0 ] && [ -d "$HOME/.local/share/cmux/orch/.git" ]; then
  git -C "$HOME/.local/share/cmux/orch" add -A >/dev/null 2>&1 || true
  git -C "$HOME/.local/share/cmux/orch" commit -q -m "orch $today" >/dev/null 2>&1 || true
fi

# 이전 데스크("☀" 로 시작하는 워크스페이스) 정리. 데스크 pane 은 상태와 무관하게 닫는다
# (cmux 가 알려 주는 "working" 은 멈춘 세션에도 남아 있을 수 있어 기준으로 쓰지 않는다).
# 데스크가 아닌 세션은 건드리지 않는다.
# brief 는 cwd 를 "~/..." 로 내놓는다. ${VAR/#$HOME/~} 는 bash 가 ~ 를 다시 홈 경로로 펼쳐 버려 쓸 수 없다.
desk_cwd="~${BRIEF_CWD#"$HOME"}"
if [ "${MORNING_BRIEF_KEEP_OLD:-}" != "1" ]; then
  for ws in $(cmux rpc workspace.list '{}' | jq -r '.workspaces[] | select((.custom_title // .title // "") | startswith("☀")) | .id'); do
    # 데스크가 아닌 세션이 같이 있으면 워크스페이스는 두고 데스크 pane 만 닫은 뒤 "☀" 표시를 뗀다.
    others=$("$HOME/.local/bin/brief" sessions | jq -r --arg ws "$ws" --arg d "$desk_cwd" '[.[] | select(.workspace == $ws and .cwd != $d)] | length')
    if [ "${others:-0}" -gt 0 ]; then
      for p in $("$HOME/.local/bin/brief" sessions | jq -r --arg ws "$ws" --arg d "$desk_cwd" '.[] | select(.workspace == $ws and .cwd == $d) | .panel'); do
        cmux close-surface --surface "$p" --workspace "$ws" --force >/dev/null 2>&1 || true
      done
      cmux rename-workspace --workspace "$ws" "이전 데스크에서 남은 세션" >/dev/null 2>&1 || true
      continue
    fi
    cmux workspace close "$ws" --force >/dev/null 2>&1 || true
  done
fi

# Sessions 패널은 "☀" 로 시작하는 워크스페이스를 데스크로 보고 맨 위에 고정한다.
# 데스크도 다른 에이전트처럼 sib 로 띄운다(제약 architecture-one-agent-control-path, 설계 §5 4단계):
# 띄우기·보기(sib list)·보내기·멈추기(sib kill)가 같은 길이다. --no-report: 데스크는 자기 정의를 따른다.
# sib 는 에이전트 입력창이 뜰 때까지 기다렸다가 첫 글을 보내므로(최대 30초 남짓) 뒤에서 돌린다:
# 자동화의 30초 제한에 걸리지 않고, 데스크가 뜨는 시점과 아래 확장 실행 시점도 전과 같다.
# 자동화가 pane 안에서 돌더라도 데스크를 그 pane 의 자식으로 기록하지 않게 pane 변수를 지운다.
# cmux 자동화는 명령이 끝나면 그 프로세스 그룹 전체를 SIGHUP→SIGTERM→SIGKILL 로 정리한다.
# 그냥 & 로 띄우면 sib 가 워크스페이스만 만들고 함께 죽는다(로그에 시작 줄만 남는다).
# 그래서 띄우기를 새 세션(setsid)에서 돌린다. macOS 에는 setsid 명령이 없어 perl 의 POSIX::setsid 를 쓴다.
# 그래도 신호로 죽으면 그 이유를 로그에 남긴다(SIGKILL 은 잡을 수 없다).
SIB="${MORNING_BRIEF_SIB:-$HOME/.local/bin/sib}"
LOG="$HOME/.cache/cmux/morning-brief.log"
desk_slug="desk-${today#*-}-$(date +%H%M%S)"
desk_title="☀ Desk ${today#*-}"
desk_spawn() {
  for sig in HUP INT TERM; do
    # shellcheck disable=SC2064
    trap "echo \"[\$(date '+%F %T')] [morning-brief] sib spawn $desk_slug killed by SIG$sig\"; exit 1" "$sig"
  done
  unset CMUX_WORKSPACE_ID CMUX_SURFACE_ID CMUX_PANEL_ID CMUX_TAB_ID
  echo "[$(date '+%F %T')] sib spawn $desk_slug${MORNING_BRIEF_HANDOVER:+ (handover: $MORNING_BRIEF_HANDOVER)}"
  # BRIEF_DESK_REMOTE (local.env): every desk, morning or handover, starts with Remote Control on
  # under that one name, so a phone finds today's desk by name. Unset: no Remote Control.
  # --allow-dialog: 신뢰하지 않은 폴더라도 데스크 pane 은 연다. 데스크가 없으면 알려 줄 곳이 없고, 이 pane 은 사용자가 본다.
  "$SIB" spawn "$desk_slug" --allow-dialog --agent orch --plugin-dir "$MOD" --new-workspace --name "$desk_title" \
    ${BRIEF_DESK_REMOTE:+--remote-control "$BRIEF_DESK_REMOTE"} \
    --workdir "$BRIEF_CWD" --no-report -- "$(cat "$PROMPT")" \
    || { rc=$?; echo "[$(date '+%F %T')] [morning-brief] sib spawn $desk_slug failed (exit $rc)"; }
}
export -f desk_spawn
export SIB MOD PROMPT BRIEF_CWD desk_slug desk_title
[ -n "${BRIEF_DESK_REMOTE:-}" ] && export BRIEF_DESK_REMOTE
perl -MPOSIX -e 'POSIX::setsid() > 0 or die "setsid: $!\n"; exec @ARGV or die "exec: $!\n"' \
  "$BASH" -c desk_spawn >>"$LOG" 2>&1 </dev/null &
# 자식이 setsid 로 그룹을 떠나기 전에 이 스크립트가 끝나면 그룹 정리에 같이 걸린다(실제로 걸렸다).
# 떠난 것을 확인할 때까지(최대 2초) 기다린다.
spawn_pid=$! my_pgid=$(ps -o pgid= -p $$ | tr -d ' ')
for _ in $(seq 40); do
  child_pgid=$(ps -o pgid= -p "$spawn_pid" 2>/dev/null | tr -d ' ') || true
  { [ -z "$child_pgid" ] || [ "$child_pgid" != "$my_pgid" ]; } && break
  sleep 0.05
done
[ "${child_pgid:-}" = "$my_pgid" ] && echo "[$(date '+%F %T')] [morning-brief] $desk_slug still in the automation's process group after 2s; it may be killed" >>"$LOG"
[ -n "${MORNING_BRIEF_WAIT:-}" ] && wait   # 테스트: 띄우기가 끝날 때까지 기다린다

[ "$HANDOVER" = 1 ] && exit 0   # 교대는 데스크만 바꾼다: 아침 확장은 하루 한 번

# 페르소나(L2)가 덧붙이는 아침 작업: ~/.config/cmux/morning-brief.d/*.sh 를 이름순으로 실행한다.
# L1 은 데스크만 띄운다. 각 스크립트는 TODAY 를 받고, 실패해도 다른 스크립트는 계속 돈다.
# 확장도 데스크처럼 새 세션(setsid)에서 돌린다. 확장의 판정 명령과 pane 준비 대기를 합치면 자동화의
# 30초 제한을 넘고, 그러면 cmux 가 그룹을 정리해 뒤쪽 확장은 시작도 못 한다(실제로 그랬다:
# `cmux automation logs` 에 "command timed out after 30.0 seconds", 뒤쪽 확장의 기록은 며칠째 비어 있었다).
# 확장 하나는 MORNING_BRIEF_EXT_TIMEOUT 초(기본 300)까지 돈다. 넘으면 그 확장만 끝내고 다음으로 간다.
# 확장마다 결과와 걸린 시간을, 그리고 확장의 출력을 morning-brief.log 에 남긴다.
export TODAY="$today"
EXT_DIR="$HOME/.config/cmux/morning-brief.d"
EXT_LOG="$HOME/.cache/cmux/morning-brief.log"
EXT_TIMEOUT="${MORNING_BRIEF_EXT_TIMEOUT:-300}"
run_exts() {
  local ext name start rc
  for ext in "$EXT_DIR"/*.sh; do
    [ -f "$ext" ] || continue
    name=$(basename "$ext") start=$SECONDS rc=0
    # alarm 은 exec 뒤에도 남는다: 제한을 넘으면 확장의 bash 가 SIGALRM(142)으로 끝난다.
    perl -e 'alarm shift; exec @ARGV or die "exec: $!\n"' "$EXT_TIMEOUT" bash "$ext" || rc=$?
    case $rc in
      0)   echo "[$(date '+%F %T')] [morning-brief] $name ok ($((SECONDS - start))s)" ;;
      142) echo "[$(date '+%F %T')] [morning-brief] $name timed out after ${EXT_TIMEOUT}s" ;;
      *)   echo "[$(date '+%F %T')] [morning-brief] $name failed (exit $rc, $((SECONDS - start))s)" ;;
    esac
  done
}
export -f run_exts
export EXT_DIR EXT_TIMEOUT
perl -MPOSIX -e 'POSIX::setsid() > 0 or die "setsid: $!\n"; exec @ARGV or die "exec: $!\n"' \
  "$BASH" -c run_exts >>"$EXT_LOG" 2>&1 </dev/null &
# 데스크 띄우기와 같다: 자식이 그룹을 떠난 것을 확인할 때까지(최대 2초) 기다린다.
ext_pid=$! my_pgid=$(ps -o pgid= -p $$ | tr -d ' ')
for _ in $(seq 40); do
  ext_pgid=$(ps -o pgid= -p "$ext_pid" 2>/dev/null | tr -d ' ') || true
  { [ -z "$ext_pgid" ] || [ "$ext_pgid" != "$my_pgid" ]; } && break
  sleep 0.05
done
if [ "${ext_pgid:-}" = "$my_pgid" ]; then
  echo "[$(date '+%F %T')] [morning-brief] extensions still in the automation's process group after 2s; they may be killed" >>"$EXT_LOG"
fi
if [ -n "${MORNING_BRIEF_WAIT:-}" ]; then wait; fi   # 테스트: 확장이 끝날 때까지 기다린다
