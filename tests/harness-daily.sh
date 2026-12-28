#!/bin/bash
# Tests for harness-daily.py role classification. Never touch real records/transcripts;
# verify with hand-built sessions and records only.
# Usage: tests/harness-daily.sh   Exit: 0 = all pass

set -uo pipefail

HARNESS=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$HARNESS/scripts/harness-daily.py"
[[ -f "$SCRIPT" ]] || { echo "not found: $SCRIPT" >&2; exit 1; }

python3 - "$SCRIPT" <<'PY'
import importlib.util
import os
import sys
from datetime import datetime, timedelta

spec = importlib.util.spec_from_file_location('daily', sys.argv[1])
d = importlib.util.module_from_spec(spec)
spec.loader.exec_module(d)

fails = 0


def ok(name, cond, got=''):
    global fails
    if cond:
        print(f'ok   {name}')
    else:
        print(f'FAIL {name} {got}')
        fails += 1


def sess(source, cwd, start, cmds):
    s = d.Session(source, 'sid', cwd, start)
    for c in cmds:
        d.add_cmd(s, start, 'bash', c)
    return s


def rec(name, cwd, created, kind='claude', owner='', boss='', topology='tab', src='record',
        work=''):
    return {'name': name, 'cwd': cwd, 'created': created, 'kind': kind,
            'owner': owner, 'boss': boss, 'topology': topology, 'src': src,
            'work': work}


T0 = datetime(2026, 11, 25, 10, 0, tzinfo=d.JST)
WT = '/home/dev/.herdr/worktrees/repo-a/feature-x'
CHECKOUT = '/home/dev/src/repo-a'

# 1. Role determined by name
for name, want in [
    ('pm-repo-a', d.ROLE_PM),
    ('pm-repo-a-9f3c', d.ROLE_PM),
    ('manager-repo-a', d.ROLE_MANAGER),
    ('manager-repo-a-9f3c', d.ROLE_MANAGER),
    ('orchestrate-nanco-3151', d.ROLE_ORCH),
    ('orchestrate-noissue-fix', d.ROLE_ORCH),
    ('claude-orch-3151', d.ROLE_ORCH),
    ('consult-codex', d.ROLE_CONSULT),
    ('claude-review-1983', ''),  # child classification is not decided by name
    ('pi-seo-doc', ''),
]:
    got = d.role_of_name(name)
    ok(f'role of {name} is {want or "(none)"}', got == want, f'got {got}')

# 1b. Sessions without transcripts get an estimated classification from the name
for name, want in [
    ('claude-impl-3721', d.ROLE_IMPLEMENT),
    ('codex-3589-release-mr', d.ROLE_IMPLEMENT),
    ('claude-design-3721', d.ROLE_DESIGN),
    ('claude-review-1983', d.ROLE_CONSULT),
    ('codex-security-627-r4', d.ROLE_CONSULT),
    ('claude-posthog-flutter', ''),
]:
    got = d.kind_of_name(name)
    ok(f'kind of {name} is {want or "(none)"}', got == want, f'got {got}')

# 2. Worktree sessions resolve their name by matching the recorded path (not inferred)
s = sess('claude', WT, T0, [])
d.assign_roles([s], [rec('claude-orch-3151', WT, T0)])
ok('worktree session takes the recorded name', s.name == 'claude-orch-3151', s.name)
ok('worktree session is orchestrator', s.role == d.ROLE_ORCH, s.role)
ok('worktree name is not a guess', s.role_inferred is False)

# 3. A different kind in the same worktree does not borrow the name
s = sess('codex', WT, T0, [])
d.assign_roles([s], [rec('claude-orch-3151', WT, T0, kind='claude')])
ok('other kind does not inherit the name', s.name == '', s.name)
ok('other kind is inferred', s.role_inferred is True)

# 4. Checkout is not bound by name (PM and manager share the repo)
s = sess('claude', CHECKOUT, T0, [])
d.assign_roles([s], [rec('manager-repo-a', CHECKOUT, T0)])
ok('checkout session is not named from a record', s.name == '', s.name)
ok('checkout session without evidence has no role', s.role == d.ROLE_NONE, s.role)

# 5. Sessions without records are inferred from commands
cases = [
    ('PM', ['~/.local/share/harness/bin/herdr-agent.sh ask manager-repo-a /tmp/req.md'], d.ROLE_PM),
    ('manager', ['~/.local/share/harness/bin/herdr-agent.sh ensure child-a --kind claude'], d.ROLE_MANAGER),
    ('orchestrator', ['~/.local/share/harness/bin/phase-run.sh team-implement --task-file x'], d.ROLE_ORCH),
    ('none', ['git status --short'], d.ROLE_NONE),
]
for label, cmds, want in cases:
    s = sess('cursor', CHECKOUT, T0, cmds)
    d.assign_roles([s], [])
    ok(f'{label} inferred from commands', s.role == want, s.role)
    ok(f'{label} is marked as inferred', s.role_inferred is True)

# 6. A session mixing ask and ensure is the PM
s = sess('cursor', CHECKOUT, T0, [
    '~/.local/share/harness/bin/herdr-agent.sh manager -- --model opus',
    '~/.local/share/harness/bin/herdr-agent.sh ask manager-repo-a /tmp/req.md',
    '~/.local/share/harness/bin/herdr-agent.sh ensure child-a --kind claude',
])
d.assign_roles([s], [])
ok('ask wins over ensure', s.role == d.ROLE_PM, s.role)

# 7. Classify children by artifact (no blanket worker role)
for label, cwd, cmds, want in [
    ('drove to PR', WT, ['[edit] src/app.ts', 'git push -u origin feature-x',
                          'glab mr create --fill'], d.ROLE_IMPLEMENT),
    ('wrote code', WT, ['[edit] src/app.ts'], d.ROLE_IMPLEMENT),
    ('wrote design doc only', WT, ['[edit] docs/design/ai-chat.md'], d.ROLE_DESIGN),
    ('wrote and committed design doc', WT, ['[edit] docs/design/ai-chat.md', 'git commit -m x'],
     d.ROLE_DESIGN),
    ('wrote TASK_FILE', WT,
     ['[edit] /home/dev/.local/share/harness/tasks/nanco-next/x/plan.yml'], d.ROLE_DESIGN),
    ('wrote and committed TASK_FILE', WT,
     ['[edit] /home/dev/.local/share/harness/tasks/nanco-next/x/task-NANCO-3596.md',
      'git commit -F /tmp/commit-msg.txt'], d.ROLE_IMPLEMENT),
    ('wrote TASK_FILE and only checked ancestry', WT,
     ['[edit] /home/dev/.local/share/harness/tasks/nanco-next/x/task-NOLINEAR-review.md',
      'git merge-base --is-ancestor origin/main HEAD'], d.ROLE_DESIGN),
    ('researched and replied', WT, ['~/.local/share/harness/bin/external-ask.sh --to pi --prompt q'], d.ROLE_CONSULT),
    ('ran a build in worktree', WT, ['pnpm --filter app build'], d.ROLE_IMPLEMENT),
    ('only investigated via npm', WT, ['npm view cn@0.5.2 version'], d.ROLE_CONSULT),
    ('only read in worktree', WT, ['git status --short'], d.ROLE_CONSULT),
    ('only read in checkout', CHECKOUT, ['git status --short'], ''),
]:
    s = sess('codex', cwd, T0, cmds)
    got = d.work_kind(s)
    ok(f'work kind: {label} is {want or "(none)"}', got == want, f'got {got}')

# 8. A child that implemented is not the orchestrator even if it used phase-run.sh
s = sess('claude', WT, T0, [
    '/home/dev/.local/share/harness/bin/phase-run.sh --show-map --tier=M',
    '[edit] apps/help/src/x.ts',
])
d.assign_roles([s], [rec('claude-impl-3721', WT, T0)])
ok('implementing child stays orchestrate', s.role == d.ROLE_IMPLEMENT, s.role)
ok('the recorded child name is kept', s.recorded is True, s.recorded)

# 8b. Recorded work kind wins over the artifact
s = sess('claude', WT, T0, ['[edit] src/app.ts', 'git commit -m x'])
d.assign_roles([s], [rec('architect-api-shape', WT, T0, work='architect')])
ok('a recorded work kind wins over the transcript', s.role == d.ROLE_DESIGN, s.role)
ok('a recorded work kind is not a guess', s.role_inferred is False)

s = sess('claude', WT, T0, ['git status --short'])
d.assign_roles([s], [rec('architect-api-shape', WT, T0, work='consult')])
ok('work=consult stays consult without evidence', s.role == d.ROLE_CONSULT, s.role)

s = sess('claude', WT, T0, ['git status --short'])
d.assign_roles([s], [rec('orchestrate-nanco-3151', WT, T0, work='orchestrate')])
ok('work=orchestrate is the orchestrator', s.role == d.ROLE_ORCH, s.role)

s = sess('claude', WT, T0, ['git status --short'])
d.assign_roles([s], [rec('architect-api-shape', WT, T0, work='')])
ok('an empty work kind falls back to the transcript', s.role == d.ROLE_CONSULT, s.role)

# 9. The orchestrator runs in checkout and is not demoted by phase-run or deploy push
s = sess('claude', CHECKOUT, T0, [
    '/home/dev/.local/share/harness/bin/phase-run.sh --phase=deploy --task-file /tmp/tf.md',
    'git push origin release',
])
d.assign_roles([s], [])
ok('a checkout coordinator keeps orchestrator', s.role == d.ROLE_ORCH, s.role)

# 10. Token and cost accounting normalizes 3 CLIs into one shape
book = d.UsageBook()
book.add('m', fresh=2, read=900, write=100, out=10, msg_id='msg-1')
book.add('m', fresh=2, read=900, write=100, out=10, msg_id='msg-1')  # rewrite of the same response
u = book.by_model['m']
ok('the same message id is counted once', u.reqs == 1, u.reqs)
ok('claude billed input is fresh + read + write', u.billed == 1002, u.billed)
ok('cache rate is read / billed', round(u.cache_rate, 1) == 89.8, u.cache_rate)

book = d.UsageBook()
book.add('c', fresh=1000 - 900, read=900, peak=1000)
u = book.by_model['c']
ok('codex billed input keeps the reported total', u.billed == 1000, u.billed)
ok('codex cache rate is read / total', round(u.cache_rate, 1) == 90.0, u.cache_rate)

book = d.UsageBook()
book.add('small', fresh=10)
book.add('big', fresh=1000)
ok('the main model is the one with the most input', book.main_model() == 'big',
   book.main_model())

# 10b. Prefer recorded $, else list price, else None
d._PRICES = {'m': {'input': 8, 'output': 40, 'cacheRead': 0.4, 'cacheWrite': 10,
                   'tiers': [{'inputTokensAbove': 272000, 'input': 16, 'output': 60,
                              'cacheRead': 0.8, 'cacheWrite': 20}]}}
u = d.Usage()
u.fresh, u.read, u.write, u.out, u.peak = 100_000, 900_000, 0, 1_000, 100_000
ok('list price uses fresh / read / out', round(d.price_cost('m', u), 4) == 1.2,
   d.price_cost('m', u))
u.peak = 300_000  # one request crossed the 272k tier
ok('a request above the tier picks the higher price', round(d.price_cost('m', u), 4) == 2.38,
   d.price_cost('m', u))
ok('an unknown model has no price', d.price_cost('nope', u) is None)

book = d.UsageBook()
book.add('nope', fresh=10)
book.recorded_cost = 2.5
ok('a recorded $ wins over the price', book.cost() == 2.5, book.cost())
book = d.UsageBook()
book.add('nope', fresh=10)
ok('a session with no $ and no price stays unknown', book.cost() is None, book.cost())

# 10c. Per-model summary and unknown-$ counting
s = sess('codex', WT, T0, ['git status --short'])
s.usage.add('m', fresh=100, read=900, out=10)
s2 = sess('codex', WT, T0, [])
s2.usage.add('nope', fresh=5)
rows = d.usage_rows([s, s2])
ok('rows are grouped by model', sorted(rows['models']) == ['m', 'nope'], sorted(rows['models']))
ok('a model row counts its sessions', rows['models']['m']['sessions'] == 1)
ok('commands are counted on the session model', rows['models']['m']['cmds'] == 1,
   rows['models']['m']['cmds'])
ok('a session with no $ is counted as unknown', rows['unknown'] == 1, rows['unknown'])
ok('the session cost matches its book', rows['sessions'][0]['cost'] == s.usage.cost())

ok('human keeps the scale readable', d.human(3_833_471) == '3.83M', d.human(3_833_471))
ok('human for thousands', d.human(122_415) == '122k', d.human(122_415))

# 10d. --days includes the target date (--days 7 = last 7 days)
since, until, label = d.window('2026-11-25', 1)
ok('a single day starts at the day', since == datetime(2026, 11, 25, tzinfo=d.JST), since)
ok('a single day ends at the next midnight', until == datetime(2026, 11, 26, tzinfo=d.JST), until)
since, until, label = d.window('2026-11-25', 7)
ok('a week starts 6 days before the end date', since == datetime(2026, 11, 19, tzinfo=d.JST), since)
ok('a week label names the range', label == '2026-11-19 〜 2026-11-25', label)

# 10e. If cost records include another model, label with the larger cost
s = sess('claude', WT, T0, ['git status --short'])
s.usage.add('claude-sonnet-5-5', fresh=10)
s.usage.recorded_cost = 76.0
s.usage.recorded_by_model = {'claude-sonnet-5-5': 3.0, 'claude-fable-5-1': 69.0}
rows = d.usage_rows([s])
ok('a session is labelled by where the money went',
   rows['sessions'][0]['model'] == 'claude-fable-5-1', rows['sessions'][0]['model'])
ok('a mismatched label is counted', rows['split'] == 1, rows['split'])
ok('a labelled model missing from the transcript uses the session totals',
   rows['sessions'][0]['reqs'] == 1, rows['sessions'][0]['reqs'])
ok('a model only the recorded $ knows still gets a row',
   rows['models']['claude-fable-5-1']['billed'] == 0,
   rows['models']['claude-fable-5-1']['billed'])
ok('that row carries its cost', rows['models']['claude-fable-5-1']['cost'] == 69.0,
   rows['models']['claude-fable-5-1']['cost'])

print('')
if fails == 0:
    print('all pass')
    sys.exit(0)
print(f'{fails} failed')
sys.exit(1)
PY
