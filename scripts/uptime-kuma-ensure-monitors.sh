#!/usr/bin/env bash
#
# Ensure Circles/Carnelian HTTP + Push monitors in Uptime Kuma (Socket.IO; no REST).
# Idempotent by monitor name. Runs Node inside the uptime-kuma pod.
# Does nothing to the cluster unless you invoke it with a live kubecontext.
#
# Required: UPTIME_KUMA_USERNAME UPTIME_KUMA_PASSWORD
# Optional: UPTIME_KUMA_TOTP DRY_RUN=1 UPTIME_KUMA_NAMESPACE UPTIME_KUMA_DEPLOYMENT
# See docs/uptime-kuma-monitors.md
#
set -euo pipefail

: "${UPTIME_KUMA_USERNAME:?set UPTIME_KUMA_USERNAME}"
: "${UPTIME_KUMA_PASSWORD:?set UPTIME_KUMA_PASSWORD}"

NS="${UPTIME_KUMA_NAMESPACE:-monitoring}"
DEP="${UPTIME_KUMA_DEPLOYMENT:-uptime-kuma}"
DRY_RUN="${DRY_RUN:-0}"
UPTIME_KUMA_TOTP="${UPTIME_KUMA_TOTP:-}"
PUSH_BASE="http://uptime-kuma.monitoring.svc.cluster.local:3001"
# Circles Service=circles; Carnelian Service=carnelian-mcp. Circles /mcp/health needs Bearer — skipped.
HTTP_MONITORS_JSON='[{"name":"circles /up","url":"http://circles.circles.svc.cluster.local/up"},{"name":"carnelian /up","url":"http://carnelian-mcp.carnelian.svc.cluster.local/up"},{"name":"carnelian /mcp/health","url":"http://carnelian-mcp.carnelian.svc.cluster.local/mcp/health"}]'
# Push heartbeats: ~45m without ping → down (Carnelian sync is every 15m).
PUSH_MONITORS_JSON='[{"name":"carnelian gmail sync","interval":2700,"secretKey":"UPTIME_KUMA_PUSH_URL_SYNC"},{"name":"circles jobs","interval":2700,"secretKey":"UPTIME_KUMA_PUSH_URL_JOBS"}]'

command -v kubectl >/dev/null || { echo "error: kubectl required" >&2; exit 1; }
POD="$(kubectl -n "$NS" get pod -l "app.kubernetes.io/name=${DEP}" \
  -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
[[ -n "$POD" ]] || { echo "error: no ${DEP} pod in ${NS}" >&2; exit 1; }

# Defaults from louislam/uptime-kuma@1.23.16 EditMonitor.vue. Creds via env only.
kubectl -n "$NS" exec -i "$POD" -- \
  env UPTIME_KUMA_USERNAME="$UPTIME_KUMA_USERNAME" \
      UPTIME_KUMA_PASSWORD="$UPTIME_KUMA_PASSWORD" \
      UPTIME_KUMA_TOTP="$UPTIME_KUMA_TOTP" \
      DRY_RUN="$DRY_RUN" \
      HTTP_MONITORS_JSON="$HTTP_MONITORS_JSON" \
      PUSH_MONITORS_JSON="$PUSH_MONITORS_JSON" \
      PUSH_BASE="$PUSH_BASE" \
  node <<'NODE'
const {io}=require("socket.io-client");
const url="http://127.0.0.1:3001", user=process.env.UPTIME_KUMA_USERNAME,
  pass=process.env.UPTIME_KUMA_PASSWORD, totp=process.env.UPTIME_KUMA_TOTP||"",
  dry=process.env.DRY_RUN==="1",
  httpDesired=JSON.parse(process.env.HTTP_MONITORS_JSON||"[]"),
  pushDesired=JSON.parse(process.env.PUSH_MONITORS_JSON||"[]"),
  pushBase=(process.env.PUSH_BASE||"").replace(/\/$/,"");
const defaults={
  type:"http",name:"",parent:null,url:"https://",method:"GET",interval:60,
  retryInterval:60,resendInterval:0,maxretries:0,timeout:48,notificationIDList:{},
  ignoreTls:false,upsideDown:false,packetSize:56,expiryNotification:false,
  maxredirects:10,accepted_statuscodes:["200-299"],dns_resolve_type:"A",
  dns_resolve_server:"1.1.1.1",docker_container:"",docker_host:null,proxyId:null,
  mqttUsername:"",mqttPassword:"",mqttTopic:"",mqttSuccessMessage:"",authMethod:null,
  oauth_auth_method:"client_secret_basic",httpBodyEncoding:"json",
  kafkaProducerBrokers:[],kafkaProducerSaslOptions:{mechanism:"None"},
  kafkaProducerSsl:false,kafkaProducerAllowAutoTopicCreation:false,gamedigGivenPortOnly:true,
};
function genToken(n=32){const a="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
  let s=""; for(let i=0;i<n;i++) s+=a[Math.floor(Math.random()*a.length)]; return s;}
function connect(){const s=io(url,{transports:["websocket"],reconnection:false});
  return new Promise((res,rej)=>{const t=setTimeout(()=>rej(new Error("info timeout")),15000);
    s.once("info",()=>{clearTimeout(t);res(s);}); s.once("connect_error",e=>{clearTimeout(t);rej(e);});});}
function emit(s,ev,...a){return new Promise((res,rej)=>{const t=setTimeout(()=>rej(new Error("timeout "+ev)),20000);
  s.emit(ev,...a,ack=>{clearTimeout(t);res(ack);});});}
function once(s,ev,ms=20000,fb){return new Promise((res,rej)=>{
  const t=setTimeout(()=>fb!==undefined?res(fb):rej(new Error("timeout "+ev)),ms);
  s.once(ev,v=>{clearTimeout(t);res(v);});});}
function cfgOf(n){let c=n&&n.config; if(typeof c==="string"){try{c=JSON.parse(c);}catch{c={};}} return c||{};}
function pushUrl(tok){return `${pushBase}/api/push/${tok}?status=up&msg=OK&ping=`;}
(async()=>{
  const s=await connect();
  const monitorsP=once(s,"monitorList"), notesP=once(s,"notificationList",20000,{});
  const login=await emit(s,"login",{username:user,password:pass,token:totp});
  if(!login||login.ok!==true){console.error("login failed",JSON.stringify(login)); process.exit(1);}
  const byName=new Map(Object.values(await monitorsP||{}).map(m=>[m.name,m]));
  const noteIds={};
  for(const n of Object.values(await notesP||{})){
    if(!n) continue;
    const topic=String(cfgOf(n).ntfytopic||cfgOf(n).topic||"");
    if(n.isDefault===true||topic.includes("watchtower-alerts")||/ntfy/i.test(String(n.name||"")))
      noteIds[n.id]=true;
  }
  let created=0, skipped=0;
  for(const item of httpDesired){
    if(byName.has(item.name)){console.log("skip (exists): "+item.name); skipped++; continue;}
    console.log((dry?"would create":"create")+": "+item.name+" -> "+item.url);
    if(dry){created++; continue;}
    const ack=await emit(s,"add",{...defaults,name:item.name,url:item.url,notificationIDList:{...noteIds}});
    if(!ack||ack.ok!==true){console.error("add failed",item.name,JSON.stringify(ack)); process.exit(1);}
    created++;
  }
  const pushOut=[];
  for(const item of pushDesired){
    let mon=byName.get(item.name);
    if(mon){console.log("skip (exists): "+item.name); skipped++;}
    else {
      const tok=genToken();
      console.log((dry?"would create":"create")+`: ${item.name} (push ${item.interval}s)`);
      if(!dry){
        const ack=await emit(s,"add",{...defaults,type:"push",name:item.name,url:"",
          interval:item.interval,retryInterval:item.interval,maxretries:0,pushToken:tok,
          notificationIDList:{...noteIds}});
        if(!ack||ack.ok!==true){console.error("add failed",item.name,JSON.stringify(ack)); process.exit(1);}
        const got=await emit(s,"getMonitor",ack.monitorID);
        mon=(got&&got.monitor)||{pushToken:tok,id:ack.monitorID,name:item.name};
        byName.set(item.name,mon);
      } else { mon={pushToken:tok,name:item.name}; }
      created++;
    }
    let tok=mon.pushToken||mon.push_token||"";
    if(!tok&&!dry){const got=await emit(s,"getMonitor",mon.id); mon=(got&&got.monitor)||mon;
      tok=mon.pushToken||mon.push_token||"";}
    if(!tok){console.error("missing pushToken",item.name); process.exit(1);}
    pushOut.push({name:item.name,secretKey:item.secretKey,pushUrl:pushUrl(tok),interval:item.interval});
  }
  console.log(JSON.stringify({ok:true,dry_run:dry,created,skipped,
    notifications_attached:Object.keys(noteIds).length,push:pushOut}));
  s.close(); process.exit(0);
})().catch(e=>{console.error("error:",e&&e.message?e.message:e); process.exit(1);});
NODE
