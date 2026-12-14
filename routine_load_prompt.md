The live instructions are in the Claude scheduled task "Supply Project Dashboard: nightly data load"
(https://claude.ai/code/routines/trig_012AYFCb2sRYKLrJzyCr5E4y), 11:15 UTC daily, Sonnet, Full internet environment, no connectors.
The password sits only in that task's instructions (line PASSWORD=...) and in Google secret spd-gate-token. Never copy it here.
Hand-off service: https://spd-gate-148208473874.us-west1.run.app/site/<name> (Cloud Run spd-gate, deploy from gate/ with
  gcloud run deploy spd-gate --source . --region us-west1 --allow-unauthenticated --set-secrets GATE_TOKEN=spd-gate-token:latest).
