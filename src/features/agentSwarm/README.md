# Agent Swarm (agent profile banner)

The banner on your own agent's profile that shows what this agent would review, and starts a run. It mirrors iOS's `AgentSwarm*` views and is mounted in `AgentDetailPane`.

- `fetchSwarm.ts` reads today's slates for the sports the agent covers. `swarm.ts` turns them into counts. Every number is counted from those rows; a source that didn't load shows a dash, never zero.
- NBA and NCAAB use today's Eastern date. Football uses the earliest Tuesday-to-Monday week with games left, like the agent engine. Started, final and postponed games are left out.
- An agent with open tickets gets the one-line version, which hides itself if nothing loaded.
- `AgentSwarmCard.tsx` starts the same generation as the profile's own run button, so the same plan limits and cooldowns apply. This folder has no limits of its own.

Differences from iOS: a button instead of the swipe control, no "runs left" text, no explainer animation, and progress shows in the profile's existing run terminal.

Tests: `npx vitest run src/features/agentSwarm`
