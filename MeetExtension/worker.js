importScripts('detector.js');
// Only the worker and popup can access the secret, never the Meet page or content script.
chrome.storage.local.setAccessLevel({accessLevel:'TRUSTED_CONTEXTS'}).catch(()=>{});
chrome.runtime.onMessage.addListener((message,sender,respond)=>{
  if (message?.type !== 'meet-observation' || sender.id !== chrome.runtime.id || sender.frameId !== 0 || !sender.tab || CBMeet.meetingCode(sender.url) !== message.event?.meetingCode) return;
  (async()=>{
    const {pairingToken}=await chrome.storage.local.get('pairingToken');
    if (!/^[a-f0-9]{64}$/.test(pairingToken||'')) return {captureImages:false};
    const response=await fetch('http://127.0.0.1:57407/v1/meet',{method:'POST',headers:{'Content-Type':'application/json','Authorization':'Bearer '+pairingToken},body:JSON.stringify(message.event),signal:AbortSignal.timeout(3000),redirect:'error',cache:'no-store'});
    if (!response.ok) throw new Error('連携コードまたはアプリ設定を確認してください');
    const result=await response.json();
    await chrome.storage.session.set({lastConnected:Date.now(),lastError:''});
    return {captureImages:result.captureImages===true};
  })().then(respond).catch(async()=>{await chrome.storage.session.set({lastError:'アプリを起動してMeet自動記録と連携コードを確認してください。'});respond({captureImages:false});});
  return true;
});
