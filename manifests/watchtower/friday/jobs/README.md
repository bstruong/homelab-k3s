# One-off Friday baseline Job

Not applied by `./deploy.sh`. Pin SHAs in `baseline-job.yaml`, then:

```bash
kubectl apply -f manifests/watchtower/friday/jobs/entrypoint-configmap.yaml
kubectl create -f manifests/watchtower/friday/jobs/baseline-job.yaml
```

Reuses SA `friday-runner`, PVC `friday-data`, `registry-pull`. `jarvis-session` holds `lease/jarvis-gpu` so Odysseus will not wake JARVIS.
