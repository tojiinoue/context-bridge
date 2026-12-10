const status=document.querySelector('#status');
async function refresh(){const {pairingToken}=await chrome.storage.local.get('pairingToken'); const {lastConnected,lastError}=await chrome.storage.session.get(['lastConnected','lastError']);status.textContent=!pairingToken?'未連携です。':lastError|| (lastConnected&&Date.now()-lastConnected<15000?'アプリと接続中です。':'設定済み。Meetを開くと接続します。');}
document.querySelector('#save').onclick=async()=>{const token=CBMeet.parsePairingCode(document.querySelector('#code').value);if(!token){status.textContent='Macアプリからコピーしたコードを貼り付けてください。';return;}await chrome.storage.local.set({pairingToken:token});await chrome.storage.session.remove('lastError');document.querySelector('#code').value='';await refresh();};
document.querySelector('#disconnect').onclick=async()=>{await chrome.storage.local.remove('pairingToken');await chrome.storage.session.clear();await refresh();};
refresh();
