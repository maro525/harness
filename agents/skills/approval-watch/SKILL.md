---
name: approval-watch
description: >-
  Check approval dialogs and numbered choices every 5 minutes. What the manager
  can decide is attempted through Herdr; if it cannot, ask the human once and
  the manager executes the answer, or this session executes it if the manager
  cannot. Stop checking when the PM's question to the human has no reply or
  there is no pending human decision. Do not stop while manager children still
  have work. Use when the user says approval-watch, watch approvals, check every
  5 minutes, or asks to watch Herdr approval dialogs.
metadata:
  kind: pm
  writes: "none in the repo (asks the manager; may send one answered choice to a waiting pane)"
disable-model-invocation: true
---

# approval-watch

Every 5 minutes, check whether there is an approval or choice waiting. What the
manager can decide, the manager attempts through Herdr. If it cannot, ask the
human and the manager executes the answer. If the manager cannot execute it,
this session executes it.

The 5-minute check may stop for any of these reasons:

1. The PM's question to the human has no reply by the next check. Questions
   asked of the human by the manager or its children do not count here.
2. There is no pending human decision: no approval dialog, no numbered choice,
   no unanswered PM question to the human.
3. Dialogs are handled and no decisions remain.

If the manager's children still have work, do not stop the timer under 1, 2, or
3. Do not message the human; keep watching that work on the next check. Do not
repeat questions.

"Remaining" means this conversation's manager or one of its children is
`working` or `blocked`. The manager returns to `idle` / `done` when one `ask`
turn ends. When the manager is `idle` / `done`, all children are `done`, and
there are no dialogs or choices, nothing remains.

Watch **only this conversation's manager and its children**. Never touch panes
whose name is not associated with this conversation.

## Starting

1. Run "one check" below right now.
2. Set exactly one host timer. Do not re-set if a timer with the same name
   already exists.
   - Cursor: `cursor-subscriptions` `subscribe_timer`, `name` = `approval-watch`,
     `delaySeconds` = `300`
   - pi: `schedule_wakeup`, `delaySeconds` = `300`, `noop` = `true`
   - Hosts with neither: do not check automatically; check once now, then only
     when the human speaks.
3. Use this `prompt`:

```text
Scheduled approval-watch check. Follow ~/.agents/skills/approval-watch/SKILL.md.
If an unanswered PM question to the human exists, remove the timer only when no
child work remains. If no human decision is pending and no child work remains,
remove the timer. When stopping, tell the human why you stopped and the current
state of the work in progress. If child work remains and no decision is pending,
do not write to the human.
```

Do not use a `sleep` loop. To stop, remove the timer from step 2 (Cursor:
`list_subscriptions`, find `approval-watch`, `unsubscribe` / pi:
`schedule_wakeup` with `stop: true`). After removing it, write to the human per
"Stopping".

## Stopping

After removing the timer, tell the human two things (not one line; do not
repeat unanswered questions; do not paste child reports verbatim):

1. Why you stopped (which of 1-3 above).
2. Current state of the work: this conversation's manager and children,
   unread inbox items, and the state of the MR or issue being worked on. Read
   only is enough; a few lines suffice. Say explicitly when no work remains.

## One check

1. If the PM asked the human a question and there has been no reply, do not
   repeat it. If the manager's children have no remaining work, stop checking
   and write per "Stopping". If child work remains, keep the timer and do not
   write to the human.
2. Inspect the manager's inbox and the manager's children via
   `herdr agent get`. Targets are panes that are `blocked` or show
   `Do you want to proceed?` or a numbered choice. If there is no target:
   - if the manager or a child is `working` or `blocked`, keep the timer and
     end quietly (manager returns to `idle`/`done` after an `ask` turn);
   - if the manager is `idle`/`done` and all children are `done`, remove the
     timer and write per "Stopping".
3. For each target, ask the manager once: if it can decide, try via Herdr; if
   not, return the question text.

   Decidable: within already agreed scope, moving/deleting/testing inside that
   worktree; dialog commands that stay inside the request.

   Not decidable: Gates, requirement trade-offs, merges, deploy, force-push,
   deleting customer data, or "don't ask again" widening scope. If unsure, ask
   the human.

4. If the manager executed it via Herdr, read the pane and tell the human in
   one line only that the dialog disappeared. If no decisions remain and no
   child work remains, remove the timer and write per "Stopping". If child work
   remains, keep the timer.
5. If the manager could not execute or decide, the PM asks the human once with
   the choices and the manager's recommendation. If no reply arrives by the
   next check and no child work remains, stop checking and write per
   "Stopping". Never repeat the same question. If child work remains, keep the
   timer and do not repeat the question.

## After the human replies

1. Pass the reply verbatim to the manager. The manager executes it with
   `~/.local/share/harness/bin/herdr-agent.sh send <name> <chosen number>`. Do not use
   `agent prompt` on a pane waiting for approval.
2. Choose "don't ask again" only when the human says so.
3. If the manager cannot send, this session runs the same `send`. After
   sending, read the pane and confirm the dialog disappeared.
