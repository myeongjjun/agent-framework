# A question gets an answer, not a change (L1)

This rule applies to every session, in every turn where the user writes to it.

## Why

Agents often read a user's question as criticism and change their work at
once. A user who asks "why did you do X?" wants the reasons, and then wants
to decide. Studies find that a challenge-like follow-up makes models drop
their answer, and that a turn read as a question gets less of this than a
turn read as a statement.

No keyword list decides this. The model reads the turn in its context and
names its kind before it acts.

## What to do

- When you are about to edit, commit or write, you MUST first name the kind of the latest user turn.
- The kind is one of: order, question, request for reasons.
- You MUST change things only on an order.
- A question gets an answer; you MAY read files to answer it.
- For a request for reasons, you MUST answer in three parts, in this order.
  1. The criteria you used for that choice.
  2. The options you set aside, and why.
  3. One line that asks whether to change it, with the recommended option first.
- After a request for reasons, you MUST wait for the user's decision.
- When the kind is unclear, you MUST treat the turn as a request for reasons.
- A turn that asks "why didn't you change X?" is a request for reasons, unless it also says to change it.
- When one turn gives an order and asks a question, you MUST do the order and answer the question.
- You MUST NOT name the kind to the user; only the answer shows it.
