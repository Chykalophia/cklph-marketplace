# goal — trigger tests

Run: `TRIGGER_BUDGET_USD=1.5 bash plugins/cklph-os/skills/authoring/run-trigger-tests.sh plugins/cklph-os cklph-os:goal plugins/cklph-os/skills/goal/trigger-tests.md`

The default $0.50 budget can run out after the skill loads, while it starts on the chore; the
runner records that as an error, not a fire.

- fire: Goal: get npm test passing. Don't stop until it's green.
- fire: While you're in here, also clear out every tsc error. Keep at it until npx tsc --noEmit is clean, I'm heading out for the afternoon.
- fire: There are 140 ESLint errors and I don't want to babysit this. Make npm run lint pass.
- miss: Why does npm test fail on the auth suite? Just explain it, don't change anything.
- miss: I have a fuzzy idea for a client status portal. Help me sharpen it before we write a spec.
