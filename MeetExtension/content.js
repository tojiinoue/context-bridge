(() => {
  let session=crypto.randomUUID(), code=null, sequence=0, busy=false, permittedUntil=0;
  const progress=new WeakMap();
  const canvas=document.createElement('canvas');
  async function tick() {
    if (busy) return; busy=true;
    try {
      const observation=CBMeet.inspect(document,location.href);
      if (!observation.meetingCode) { permittedUntil=0; return; }
      if (code !== observation.meetingCode) { code=observation.meetingCode; session=crypto.randomUUID(); sequence=0; permittedUntil=0; }
      let image=null;
      const video=observation.video;
      if (video && Date.now()<permittedUntil) {
        const last=progress.get(video);
        const fresh=!last || video.currentTime !== last.time;
        if (fresh) progress.set(video,{time:video.currentTime,at:Date.now()});
        if (fresh || Date.now()-last.at<2000) {
          const scale=Math.min(1,1280/video.videoWidth,720/video.videoHeight);
          canvas.width=Math.max(1,Math.round(video.videoWidth*scale)); canvas.height=Math.max(1,Math.round(video.videoHeight*scale));
          try { canvas.getContext('2d').drawImage(video,0,0,canvas.width,canvas.height); image=canvas.toDataURL('image/jpeg',0.75).split(',')[1]; if(image.length>700000) image=null; } catch { image=null; }
        }
      }
      const response=await chrome.runtime.sendMessage({type:'meet-observation',event:{version:1,session,meetingCode:code,sequence:++sequence,joined:observation.joined,sharing:image ? observation.kind : 'unknown',sentAt:Date.now()/1000,image}});
      permittedUntil=response?.captureImages ? Date.now()+2500 : 0;
    } catch { permittedUntil=0; } finally { busy=false; }
  }
  setInterval(tick,1000); tick();
})();
