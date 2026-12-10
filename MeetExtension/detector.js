/* Meet DOM is not a public API. No largest-video or participant-name fallback. */
(function (root) {
  function meetingCode(raw) {
    try { const u = new URL(raw); return u.protocol === 'https:' && u.hostname === 'meet.google.com' && !u.port && /^\/[a-z]{3}-[a-z]{4}-[a-z]{3}$/.test(u.pathname) ? u.pathname.slice(1) : null; } catch { return null; }
  }
  function parsePairingCode(raw) { return /^cb1:[a-f0-9]{64}$/.test(raw.trim()) ? raw.trim().slice(4) : null; }
  function classify({url, leaveControls, videos}) {
    const code = meetingCode(url), joined = !!code && leaveControls > 0;
    const none = {meetingCode:code, joined, kind:'unknown', videoID:null};
    if (!joined) return none;
    const candidates = videos.filter(v => v.live && (['window','monitor','browser'].includes(v.displaySurface) || (!v.camera && v.tile && v.presentationLabel && v.presentationIcon)));
    if (candidates.length !== 1) return none;
    const v = candidates[0]; return {...none, kind:v.displaySurface ? 'local' : 'remote', videoID:v.id};
  }
  function visibleControl(element, doc) {
    if (!element.getClientRects().length || element.closest('[hidden],[aria-hidden="true"],[inert]')) return false;
    for (let n=element;n;n=n.parentElement) {
      const style=doc.defaultView.getComputedStyle(n);
      if (style.display==='none' || style.visibility==='hidden' || style.visibility==='collapse' || Number(style.opacity)===0) return false;
    }
    return true;
  }
  function inspect(doc, url) {
    const buttons = [...doc.querySelectorAll('button,[role="button"]')];
    const leaveControls = buttons.filter(b => visibleControl(b, doc) && !b.disabled && b.getAttribute('aria-disabled') !== 'true' && (b.getAttribute('jsname') === 'CQylAd' || /^(Leave call|Leave the call|通話から退出|通話を終了|退出)$/i.test(b.getAttribute('aria-label') || '') || [...b.querySelectorAll('i,span')].some(i => i.textContent.trim() === 'call_end'))).length;
    const nodes = [...doc.querySelectorAll('video')];
    const videos = nodes.map((video, id) => {
      const tracks = video.srcObject?.getVideoTracks?.() || [];
      const settings = tracks[0]?.getSettings?.() || {};
      const tile = video.closest('[data-tile-media-id]');
      const belongs = n => n.closest('[data-tile-media-id]') === tile;
      const uniqueVideo = !!tile && [...tile.querySelectorAll('video')].filter(belongs).length === 1;
      const labelled = tile ? [tile, ...tile.querySelectorAll('[aria-label]')].filter(belongs) : [];
      const presentationLabel = labelled.some(n => /^(Presentation(?: by | - ).+|Shared screen(?: of .+)?|.+のプレゼンテーション|.+が画面を共有しています)$/i.test(n.getAttribute('aria-label') || ''));
      const presentationIcon = uniqueVideo && [...tile.querySelectorAll('i,span')].filter(belongs).some(n => ['present_to_all','screen_share'].includes(n.textContent.trim()));
      return {id, live:tracks.length === 1 && tracks[0].readyState === 'live' && !tracks[0].muted && video.readyState >= 2 && video.videoWidth > 0, camera:!!settings.facingMode, displaySurface:settings.displaySurface || '', tile:uniqueVideo, presentationLabel, presentationIcon};
    });
    const result = classify({url,leaveControls,videos});
    return {...result, video:result.videoID === null ? null : nodes[result.videoID]};
  }
  const api={meetingCode,parsePairingCode,classify,inspect};
  if (typeof module === 'object') module.exports=api; else root.CBMeet=api;
})(globalThis);
