// The browser version of FaceOrb: same library, same actions as the menu bar and review window.
// Self-contained (no CDN, no external requests) so it works offline and leaks nothing.
enum WebAppPage {
    static let html = #"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>FaceOrb</title>
<link rel="manifest" href="/manifest.webmanifest?t={{TOKEN}}">
<link rel="icon" type="image/png" sizes="192x192" href="/icon-192.png">
<link rel="apple-touch-icon" href="/icon-180.png">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="FaceOrb">
<meta name="apple-mobile-web-app-status-bar-style" content="default">
<meta name="theme-color" content="#eef0f5" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#0d0e12" media="(prefers-color-scheme: dark)">
<style>
/* Liquid Glass: translucent surfaces that blur what is behind them, a bright rim along the top
   edge, a soft floating shadow. Type is monospace throughout. */
:root{
  --bg:#eef0f5;--ink:#1d1d1f;--muted:#636369;--line:rgba(60,60,90,.14);--chip:rgba(120,120,140,.12);
  --accent:#3a5bd9;--mine:#1f9d55;--review:#d97a12;--others:#8e8e93;--danger:#d93a3a;--tile:#e4e5ec;
  --glass:rgba(255,255,255,.6);--glass-strong:rgba(255,255,255,.8);--glass-pill:rgba(255,255,255,.5);--glass-on:rgba(255,255,255,.92);
  --panel:var(--glass-strong);--glow:rgba(58,91,217,.3);--lb-glass:rgba(48,48,56,.5);
  --spec:inset 0 1px 0 rgba(255,255,255,.55),inset 0 -1px 0 rgba(0,0,0,.05);
  --float:0 12px 36px rgba(20,24,60,.16),0 2px 6px rgba(20,24,60,.08);
  --lift:0 6px 16px rgba(20,24,60,.14);
  --shadow:0 1px 2px #0000000d,0 2px 8px #0000000f;--radius:16px;
  --m1:rgba(58,91,217,.2);--m2:rgba(175,82,222,.13);--m3:rgba(31,157,85,.11);--m4:rgba(255,149,0,.1);
  --mono:"JetBrains Mono","SF Mono",ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace;
  color-scheme:light;
}
@media (prefers-color-scheme:dark){:root{
  --bg:#0d0e12;--ink:#f2f2f5;--muted:#a0a0aa;--line:rgba(255,255,255,.12);--chip:rgba(255,255,255,.08);
  --accent:#7d97ff;--mine:#3ecf7a;--review:#f0a040;--others:#8e8e93;--danger:#ff6b6b;--tile:#23242a;
  --glass:rgba(30,31,38,.58);--glass-strong:rgba(34,35,43,.8);--glass-pill:rgba(255,255,255,.07);--glass-on:rgba(255,255,255,.16);
  --glow:rgba(125,151,255,.38);
  --spec:inset 0 1px 0 rgba(255,255,255,.16),inset 0 -1px 0 rgba(0,0,0,.3);
  --float:0 14px 44px rgba(0,0,0,.55),0 2px 8px rgba(0,0,0,.35);
  --lift:0 6px 16px rgba(0,0,0,.4);
  --shadow:0 1px 2px #0006,0 4px 14px #0004;
  --m1:rgba(125,151,255,.22);--m2:rgba(191,90,242,.16);--m3:rgba(62,207,122,.1);--m4:rgba(240,160,64,.08);
  color-scheme:dark}}
*{box-sizing:border-box}
html{background:var(--bg);-webkit-text-size-adjust:100%}
body{margin:0;color:var(--ink);font:13.5px/1.5 "JetBrains Mono","SF Mono",ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace;
  font-variant-ligatures:none;-webkit-font-smoothing:antialiased;text-rendering:optimizeLegibility}
/* A soft colour wash behind everything, so the glass has something to refract. */
body::before{content:"";position:fixed;inset:0;z-index:-1;pointer-events:none;background:
  radial-gradient(60% 50% at 12% 0%,var(--m1),transparent 70%),radial-gradient(50% 45% at 92% 8%,var(--m2),transparent 70%),
  radial-gradient(60% 50% at 82% 100%,var(--m3),transparent 70%),radial-gradient(50% 45% at 0% 92%,var(--m4),transparent 70%)}
h1,h2,h3{letter-spacing:-0.015em}
button,input,select{font:inherit;color:inherit}
/* The blur itself. It never goes on an element with position:fixed children (.topbar, .lb .top):
   a backdrop filter would make them fixed to that element instead of the screen, so those two
   carry it on a ::before layer. */
.topbar::before,header,.cutoffs,.bulk,.toast,nav .tabs,.lb .top::before,.lb .choice{-webkit-backdrop-filter:blur(24px) saturate(185%);backdrop-filter:blur(24px) saturate(185%)}
button{cursor:pointer;border:1px solid var(--line);background:var(--glass-pill);border-radius:999px;padding:6px 14px;box-shadow:var(--spec);
  transition:transform .15s ease,box-shadow .15s ease,background-color .15s ease,border-color .15s ease}
@media (hover:hover){
  button:where(:hover:not(:disabled)){border-color:var(--muted);transform:translateY(-1px);box-shadow:var(--spec),var(--lift)}
  button.primary:hover:not(:disabled){filter:brightness(1.07)}
}
button:where(:active:not(:disabled)){transform:scale(.97)}
button.primary{background:var(--accent);border-color:var(--accent);color:#fff;box-shadow:inset 0 1px 0 rgba(255,255,255,.35),inset 0 -1px 0 rgba(0,0,0,.12),0 4px 14px var(--glow)}
button.danger{color:var(--danger)}
button.link{border:0;background:none;box-shadow:none;transform:none;color:var(--accent);padding:4px 0}
button:disabled{opacity:.45;cursor:default}
select{border:1px solid var(--line);background-color:var(--glass-pill);border-radius:999px;padding:5px 12px;box-shadow:var(--spec)}
input[type=range]{accent-color:var(--accent)}
input[type=checkbox]{accent-color:var(--accent)}
#savePanel{width:min(440px,calc(100vw - 32px))}
#savePanel label.row{justify-content:space-between;flex-wrap:nowrap}
#savePanel select,#savePanel input[type=text]{flex:0 1 250px;width:250px;min-width:0;max-width:100%}
input[type=text]{border:1px solid var(--line);background:var(--glass-pill);border-radius:999px;padding:6px 14px;min-width:0;box-shadow:var(--spec)}
input[type=text]:focus-visible,select:focus-visible,button:focus-visible{outline:2px solid var(--accent);outline-offset:1px}
header{display:flex;flex-wrap:wrap;gap:16px;align-items:center;padding:16px;background:var(--glass);border-bottom:1px solid var(--line);box-shadow:var(--spec)}
.brand{display:flex;gap:14px;align-items:center;flex:1 1 320px;min-width:0}
.orb{width:52px;height:52px;flex:none;border-radius:50%;position:relative;overflow:hidden;
  box-shadow:0 2px 6px #0005,inset 0 1px 0 #fffc,inset 0 -1px 1px #0005}
/* Chrome reflections that turn (slowly, faster while busy), under fixed shading and a highlight. */
.orb::before{content:"";position:absolute;inset:0;border-radius:50%;
  background:conic-gradient(#f5f5f5,#808080,#dbdbdb,#525252,#ebebeb,#8c8c8c,#f5f5f5);animation:spin 8s linear infinite}
.orb::after{content:"";position:absolute;inset:0;border-radius:50%;
  background:radial-gradient(circle at 32% 28%,#fffffff2,#fff0 22%),radial-gradient(circle,#c7c7c7f2,#c7c7c700 50%),radial-gradient(circle at 35% 30%,#0000,#00000026 60%,#0000008c 100%)}
.orb.busy{box-shadow:0 2px 6px #0005,0 0 14px var(--accent),inset 0 1px 0 #fffc}
.orb.busy::before{animation-duration:1.5s}
@media (prefers-reduced-motion:reduce){.orb::before{animation:none}button,.card{transition:none}}
@keyframes spin{to{transform:rotate(360deg)}}
.brand h1{font-size:16px;margin:0}
.status{color:var(--muted);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-variant-numeric:tabular-nums}
.bar{height:4px;background:var(--chip);border-radius:2px;margin-top:6px;overflow:hidden}
.bar>i{display:block;height:100%;background:var(--accent);width:0;transition:width .3s}
.import{display:flex;gap:8px;flex:1 1 360px;flex-wrap:wrap;align-items:center}
.import input{flex:1 1 200px}
nav{display:flex;gap:8px;align-items:center;padding:8px max(16px,env(safe-area-inset-right)) 8px max(16px,env(safe-area-inset-left));border-bottom:1px solid var(--line);overflow-x:auto}
.topbar{position:sticky;top:0;z-index:5}
.topbar::before{content:"";position:absolute;inset:0;z-index:-1;pointer-events:none;background:var(--glass);box-shadow:var(--spec),0 6px 20px rgba(0,0,0,.06)}
nav>button{flex:none;white-space:nowrap}
/* The tabs: one glass capsule, with a brighter glass pill under the current tab. */
nav .tabs{display:flex;flex:none;gap:2px;padding:3px;border-radius:999px;background:var(--glass-pill);border:1px solid var(--line);box-shadow:var(--spec)}
nav .tabs button{border:0;background:none;box-shadow:none;transform:none;border-radius:999px;padding:5px 12px;white-space:nowrap;color:var(--muted)}
nav .tabs button.on{color:var(--ink);font-weight:600;background:var(--glass-on);
  box-shadow:var(--spec),0 0 0 1px var(--line),0 0 16px var(--glow),0 2px 8px rgba(0,0,0,.08)}
nav .n{display:inline-block;min-width:22px;padding:0 6px;margin-left:6px;border-radius:10px;background:var(--chip);font-size:11.5px;font-variant-numeric:tabular-nums;text-align:center}
nav .spacer{flex:1}
nav .s{display:none}
/* Monospace labels are wide: narrower windows get the short tab names. */
@media (max-width:1040px){nav .l{display:none}nav .s{display:inline}}
main{padding:16px 16px 60px}
.toolbar{display:flex;align-items:baseline;gap:12px;flex-wrap:wrap;margin-bottom:12px}
.toolbar h2{margin:0;font-size:18px}
.hint{color:var(--muted);font-variant-numeric:tabular-nums}
kbd{font:11.5px var(--mono);border:1px solid var(--line);border-bottom-width:2px;border-radius:5px;padding:0 5px;background:var(--glass-pill)}
button.primary kbd,.lb kbd{background:rgba(255,255,255,.16);border-color:rgba(255,255,255,.3);color:#fff}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(160px,1fr));gap:14px}
.card{position:relative;border-radius:var(--radius);overflow:hidden;background:var(--tile);aspect-ratio:1/1;border:1px solid var(--line);box-shadow:var(--shadow);outline:3px solid transparent;outline-offset:-3px;transition:transform .15s ease,box-shadow .15s ease}
.card:hover{transform:translateY(-2px);box-shadow:0 8px 22px #0002}
.card.b-mine{box-shadow:inset 0 -3px 0 var(--mine),var(--shadow)}
.card.b-review{box-shadow:inset 0 -3px 0 var(--review),var(--shadow)}
.card.b-others{box-shadow:inset 0 -3px 0 var(--others),var(--shadow)}
.card.sel{outline-color:var(--accent)}
.card.sel::after{content:"✓";position:absolute;top:8px;right:8px;width:22px;height:22px;border-radius:50%;background:var(--accent);color:#fff;font:700 13px/22px -apple-system,system-ui,sans-serif;text-align:center;box-shadow:0 1px 4px #0006}
.multi .card.sel .acts{display:none}
.bulk{position:fixed;left:50%;bottom:16px;transform:translateX(-50%);z-index:20;display:flex;align-items:center;gap:10px;flex-wrap:wrap;justify-content:center;max-width:calc(100vw - 32px);padding:8px 10px 8px 18px;border-radius:26px;background:var(--glass-strong);border:1px solid var(--line);box-shadow:var(--spec),var(--float)}
.bulk b{font-variant-numeric:tabular-nums}
.bulk .yes,.bulk .no{color:#fff;border:0}
.bulk .link{border:0;background:none;color:var(--accent);padding:6px 4px}
.card img{width:100%;height:100%;object-fit:cover;display:block;background:var(--tile)}
.card.v-approved .badge{background:var(--mine)}
.card.v-rejected .badge{background:var(--danger)}
.card .meta{position:absolute;left:8px;right:8px;bottom:8px;display:flex;align-items:center;gap:6px;min-width:0}
.badge{font-size:11.5px;font-weight:600;font-variant-numeric:tabular-nums;color:#fff;background:#000a;border-radius:999px;padding:2px 9px;min-width:0;max-width:100%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;box-shadow:inset 0 1px 0 #fff3}
.card .acts{margin-left:auto;display:none;gap:6px;flex:none}
.card:hover .acts,.card.sel .acts{display:flex}
.round{width:30px;height:30px;border-radius:50%;padding:0;border:0;color:#fff;font-size:15px;line-height:30px;text-align:center;box-shadow:inset 0 1px 0 #fff5,0 1px 4px #0006}
.yes{background:var(--mine)}.no{background:var(--danger)}.undo{background:#555}
.empty{text-align:center;color:var(--muted);padding:80px 20px}
.empty b{display:block;color:var(--ink);font-size:15.5px;letter-spacing:-0.015em;margin-bottom:6px}
.people{display:grid;grid-template-columns:repeat(auto-fill,minmax(120px,1fr));gap:18px}
.person{border:0;background:none;box-shadow:none;border-radius:16px;padding:0;text-align:center}
.face{width:104px;height:104px;border-radius:50%;overflow:hidden;position:relative;margin:0 auto 6px;background:var(--chip);outline:4px solid transparent}
.person.picked .face{outline-color:var(--accent)}
.face img{position:absolute;max-width:none}
/* A face the Mac already cropped (/face) just fills its circle. */
.face img.crop,.inset img.crop{position:static;width:100%;height:100%;object-fit:cover;display:block}
.inset{position:absolute;top:8px;right:8px;width:60px;height:60px;border-radius:50%;overflow:hidden;border:2px solid #fff;box-shadow:0 2px 8px #0008;background:var(--tile);z-index:1}
.inset img{position:absolute;max-width:none;width:auto;height:auto;object-fit:fill}
.panel{background:var(--glass);border:1px solid var(--line);border-radius:20px;padding:16px 18px;margin-bottom:16px;max-width:680px;box-shadow:var(--spec),var(--shadow)}
.panel h3{margin:0 0 10px;font-size:14.5px}
.stats{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:10px;margin-bottom:10px}
.stat{background:var(--chip);border-radius:12px;padding:8px 12px}.stat b{display:block;font-size:18px;letter-spacing:-0.015em;font-variant-numeric:tabular-nums}
.row{display:flex;gap:10px;flex-wrap:wrap;align-items:center;margin:8px 0}
.small{font-size:12px;color:var(--muted);font-variant-numeric:tabular-nums}
.cutoffs{position:absolute;right:16px;top:calc(100% + 8px);width:min(340px,calc(100vw - 32px));max-height:calc(100vh - 160px);overflow-y:auto;z-index:10;background:var(--glass-strong);box-shadow:var(--spec),var(--float)}
.cutoffs .x{position:absolute;top:8px;right:8px;width:26px;height:26px;padding:0;border:0;border-radius:50%;background:var(--chip);box-shadow:none;color:var(--muted);font-size:16px;line-height:26px}
.cutoffs h3,.cutoffs>div:first-of-type{padding-right:30px}
.cutoffs input{width:100%}
#autoLbl,#revLbl,#exQVal{font-variant-numeric:tabular-nums}
.lb{position:fixed;inset:0;background:#0b0b0cf0;display:flex;flex-direction:column;z-index:20}
/* The full-size view is always dark, so its glass is too. */
.lb .top{position:relative;z-index:2;display:flex;gap:8px;align-items:center;margin:10px 12px 8px;padding:6px 6px 6px 16px;border-radius:999px;color:#fff}
.lb .top::before{content:"";position:absolute;inset:0;z-index:-1;border-radius:inherit;pointer-events:none;background:var(--lb-glass);border:1px solid rgba(255,255,255,.14);
  box-shadow:inset 0 1px 0 rgba(255,255,255,.16),inset 0 -1px 0 rgba(0,0,0,.3),0 10px 30px rgba(0,0,0,.4)}
.lb button:not(.primary){color:#fff;background:rgba(255,255,255,.12);border-color:rgba(255,255,255,.18);box-shadow:inset 0 1px 0 rgba(255,255,255,.22)}
.lb .top .name{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.lb .stage{position:relative;flex:1;display:flex;align-items:center;justify-content:center;padding:0 16px 8px;min-height:0}
.lb .frame{position:relative;max-width:100%;max-height:100%}
.lb .frame img{display:block;max-width:calc(100vw - 136px);max-height:calc(100vh - 136px);max-height:calc(100dvh - 136px);object-fit:contain;border-radius:10px;box-shadow:0 10px 40px #000a}
.box{position:absolute;border:1.5px solid #fffb;border-radius:4px;cursor:pointer}
.box.best{border:3px solid #ffd60a}
.box:hover{background:#ffffff22}
.lb .nav{position:absolute;top:50%;transform:translateY(-50%);width:44px;height:44px;border-radius:50%;border:0;padding:0;background:#fff2;color:#fff;font-size:26px;line-height:44px;z-index:1}
.lb .nav:hover:not(:disabled){background:#fff4}.lb .nav:disabled{opacity:.25}
.lb .prev{left:12px}.lb .next{right:12px}
.lb .top .count{color:#aaa;font-variant-numeric:tabular-nums;white-space:nowrap}
.lb .top .x{width:34px;height:34px;flex:none;padding:0;border-radius:50%;font-size:20px;line-height:32px}
.lb .foot{color:#ccc;text-align:center;font-size:12px;padding:0 16px 10px}
@media (max-width:560px){.toolbar h2{font-size:16.5px}.panel{padding:14px}.people{gap:14px}}
.toast{position:fixed;left:50%;bottom:18px;transform:translateX(-50%);max-width:calc(100vw - 32px);background:var(--glass-strong);border:1px solid var(--line);border-radius:999px;padding:8px 18px;box-shadow:var(--spec),var(--float);z-index:30}
.err{color:var(--review)}
.lb .choice{display:flex;gap:6px;padding:3px;border-radius:999px;background:rgba(255,255,255,.08);border:1px solid rgba(255,255,255,.12);box-shadow:inset 0 1px 0 rgba(255,255,255,.14)}
.drop{flex:1 1 100%;display:flex;align-items:center;flex-wrap:wrap;gap:4px 12px;padding:4px 10px 4px 4px;border:1.5px dashed var(--line);border-radius:18px;position:relative}
.drop.over{border-color:var(--accent);background:#3a5bd914}
.drop .dropbtn{flex:1 1 auto;display:flex;align-items:center;gap:12px;border:0;background:none;box-shadow:none;transform:none;border-radius:14px;padding:6px 8px;text-align:left;min-width:0}
.drop .ic{flex:none;color:var(--accent)}
.drop b{display:block;color:var(--accent);font-weight:600}
.drop .bar{position:absolute;left:14px;right:14px;bottom:3px;margin:0;height:3px}
#phonePanel{width:min(360px,calc(100vw - 32px))}
#phonePanel .qr{display:block;width:220px;height:220px;margin:6px auto 10px;image-rendering:pixelated;background:#fff;padding:10px;border-radius:14px}
#phonePanel .url{font:12px var(--mono);word-break:break-all;color:var(--muted)}
#phonePanel ol{margin:6px 0 8px;padding-left:24px}
/* The page behind the full-size view shows through, blurred, on larger screens. .lb fills the
   screen, so its fixed children still sit where they should. */
@media (min-width:701px){.lb{background:#0b0b0cd9;-webkit-backdrop-filter:blur(24px) saturate(185%);backdrop-filter:blur(24px) saturate(185%)}}
/* Installed on a phone's home screen: keep clear of the notch and the home indicator. */
header{padding-top:max(16px,env(safe-area-inset-top));padding-left:max(16px,env(safe-area-inset-left));padding-right:max(16px,env(safe-area-inset-right))}
main{padding-bottom:calc(60px + env(safe-area-inset-bottom))}
.lb .top{margin-top:max(10px,env(safe-area-inset-top))}
/* Touch screens: no hover, so actions stay visible, buttons get bigger and keyboard hints go. */
@media (hover:none){
  .card .acts{display:flex}
  .card:hover{transform:none}
  .round{width:38px;height:38px;line-height:38px;font-size:17px}
  kbd{display:none}
  .lb .nav,.lb .foot{display:none}
  button{min-height:36px}
  nav button{min-height:40px}
  nav .tabs button{min-height:34px}
  .cutoffs .x{width:36px;height:36px;line-height:36px}
  .lb .top .x{width:38px;height:38px;line-height:36px}
}
@media (max-width:700px){
  input[type=text],select{font-size:16px}  /* iOS zooms into smaller inputs */
  header{gap:10px;padding:12px max(12px,env(safe-area-inset-right)) 12px max(12px,env(safe-area-inset-left));padding-top:max(12px,env(safe-area-inset-top))}
  .brand,.import{flex-basis:100%}
  .orb{width:40px;height:40px}
  /* Phones: the tabs become a floating glass pill at the bottom; Phone, Cutoffs and Save stay at the top. */
  nav{padding:6px max(8px,env(safe-area-inset-right)) 6px max(8px,env(safe-area-inset-left));gap:6px;overflow:visible}
  nav .spacer{display:none}
  nav>button{flex:1;padding:6px 4px;min-height:36px;font-size:12px;line-height:1.2;white-space:normal}
  nav .tabs{position:fixed;left:max(12px,env(safe-area-inset-left));right:max(12px,env(safe-area-inset-right));bottom:max(10px,env(safe-area-inset-bottom));z-index:15;
    gap:2px;padding:4px;border-radius:999px;background:var(--glass);border:1px solid var(--line);box-shadow:var(--spec),var(--float)}
  nav .tabs button{flex:1;min-width:0;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:1px;padding:5px 2px;min-height:48px;font-size:11px;border-radius:999px}
  nav .tabs button.on{background:var(--glass-on);box-shadow:var(--spec),0 0 0 1px var(--line),0 0 18px var(--glow),0 2px 8px rgba(0,0,0,.1)}
  nav .l{display:none}
  nav .s{display:inline}
  nav .n{margin-left:0;min-width:0;font-size:10.5px}
  main{padding:12px 12px calc(88px + max(10px,env(safe-area-inset-bottom)))}
  .grid{grid-template-columns:repeat(2,1fr);gap:10px}
  .people{grid-template-columns:repeat(3,1fr);gap:10px}
  .face{width:88px;height:88px}
  .inset{width:48px;height:48px}
  .cutoffs{position:fixed;left:12px;right:12px;width:auto!important;top:auto;bottom:calc(72px + max(10px,env(safe-area-inset-bottom)));max-height:70vh;z-index:16}
  .bulk,.toast{bottom:calc(72px + max(10px,env(safe-area-inset-bottom)))}
  .lb{background:#0b0b0c}
  .lb .stage{padding:0 8px 8px;margin-bottom:calc(68px + max(10px,env(safe-area-inset-bottom)))}
  .lb .frame img{max-width:calc(100vw - 16px);max-height:calc(100vh - 210px);max-height:calc(100dvh - 210px - env(safe-area-inset-top) - env(safe-area-inset-bottom))}
  .lb .top{margin-left:max(10px,env(safe-area-inset-left));margin-right:max(10px,env(safe-area-inset-right));padding:5px 5px 5px 14px}
  /* That's me / Not me: a floating glass pill over the photo, like the tab bar. */
  .lb .choice{position:fixed;left:max(12px,env(safe-area-inset-left));right:max(12px,env(safe-area-inset-right));bottom:max(10px,env(safe-area-inset-bottom));z-index:2;
    padding:5px;border-radius:999px;background:var(--lb-glass);border:1px solid rgba(255,255,255,.16);
    box-shadow:inset 0 1px 0 rgba(255,255,255,.16),inset 0 -1px 0 rgba(0,0,0,.3),0 12px 40px rgba(0,0,0,.5)}
  .lb .choice button{flex:1;padding:11px;font-size:15px;font-weight:600}
}
/* Reduce Transparency: solid surfaces, no blur, no colour wash. */
@media (prefers-reduced-transparency:reduce){
  :root{--glass:#fff;--glass-strong:#fff;--glass-pill:#f1f2f6;--glass-on:#fff;--chip:#e6e7ee;--lb-glass:#26262b}
  body::before{display:none}
  .topbar::before,header,.cutoffs,.bulk,.toast,nav .tabs,.lb,.lb .top::before,.lb .choice{-webkit-backdrop-filter:none;backdrop-filter:none}
  .lb{background:#0b0b0c}
}
@media (prefers-reduced-transparency:reduce) and (prefers-color-scheme:dark){
  :root{--glass:#1d1d22;--glass-strong:#1d1d22;--glass-pill:#2a2a31;--glass-on:#3d3d48;--chip:#2a2a31}
}
[hidden]{display:none!important}
</style>
</head>
<body>
<header>
  <div class="brand">
    <div class="orb" id="orb" aria-hidden="true"></div>
    <div style="min-width:0;flex:1">
      <h1>FaceOrb</h1>
      <div class="status" id="status">Loading…</div>
      <div class="bar" id="bar" hidden><i></i></div>
    </div>
    <button id="stop" hidden>Stop</button>
  </div>
  <form class="import" id="importForm">
    <input type="text" id="link" placeholder="Paste an album or photo link" autocomplete="off">
    <button class="primary" id="importBtn">Import</button>
    <button type="button" class="link" id="folderBtn">or scan a folder on your Mac…</button>
  </form>
  <div class="drop" id="drop">
    <button type="button" class="dropbtn" id="upBtn"><svg class="ic" aria-hidden="true" viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 15V4M7 9l5-5 5 5M5 14v5h14v-5"/></svg>
      <span><b id="upTitle">Upload photos</b><span class="small" id="upHint"></span></span></button>
    <button type="button" class="link" id="upFolderBtn" hidden>Upload a folder…</button>
    <div class="bar" id="upBar" hidden><i></i></div>
  </div>
  <input type="file" id="upFiles" multiple accept="image/*,.heic,.heif,.zip,application/zip" hidden>
  <input type="file" id="upFolder" webkitdirectory multiple hidden>
  <form class="import" id="folderForm" hidden>
    <input type="text" id="folder" placeholder="/Users/you/Pictures/Party" autocomplete="off">
    <button class="primary">Scan folder</button>
    <button type="button" class="link" id="folderCancel">Cancel</button>
  </form>
</header>
<div class="topbar">
<nav id="nav">
  <div class="tabs">
  <button data-tab="review"><span class="l">Needs review</span><span class="s">Review</span><span class="n" id="n-review">0</span></button>
  <button data-tab="mine"><span class="l">My photos</span><span class="s">Mine</span><span class="n" id="n-mine">0</span></button>
  <button data-tab="others"><span class="l">Everyone else</span><span class="s">Others</span><span class="n" id="n-others">0</span></button>
  <button data-tab="people"><span class="l">Who you are</span><span class="s">You</span></button>
  <button data-tab="privacy"><span class="l">Privacy &amp; data</span><span class="s">Privacy</span></button>
  </div>
  <span class="spacer"></span>
  <button id="installBtn" hidden>Install app</button>
  <button id="phoneBtn" hidden>Phone</button>
  <button id="cutBtn">Cutoffs</button>
  <button id="saveBtn">Save my photos</button>
</nav>
<div class="panel cutoffs" id="savePanel" hidden>
  <button type="button" class="x" aria-label="Close" title="Close (Esc)">×</button>
  <h3>Save my photos</h3>
  <label class="row">Photos <select id="exScope"><option value="mine">My photos</option><option value="mineAndReview">My photos + Needs review</option></select></label>
  <label class="row">Format <select id="exFormat"><option value="original">Original (as downloaded)</option><option value="jpeg">JPEG</option><option value="heic">HEIC (smaller, Apple devices)</option><option value="png">PNG (lossless, large)</option><option value="tiff">TIFF (lossless, very large)</option></select></label>
  <label class="row" id="exQRow">Quality <input type="range" id="exQuality" min="50" max="100" value="90"> <span id="exQVal">90%</span></label>
  <label class="row">Size <select id="exSize"><option value="0">Full size</option><option value="4096">4096 px</option><option value="2048">2048 px (good for sharing)</option><option value="1080">1080 px (social)</option></select></label>
  <label class="row">Names <select id="exNaming"><option value="original">Keep original names</option><option value="numbered">Number them (Album-001…)</option></select></label>
  <label class="row">Folder <input type="text" id="exFolder" value="~/Pictures" style="flex:1"></label>
  <label class="row">New folder <input type="text" id="exSub" value="FaceOrb - My photos" style="flex:1"></label>
  <p class="small" id="exFree"></p>
  <div class="row"><button class="primary" id="exGo">Save</button><button id="csvBtn">Download list (CSV)</button><button class="link danger" id="exUndo">Delete last saved copies</button></div>
</div>
<div class="panel cutoffs" id="phonePanel" hidden>
  <button type="button" class="x" aria-label="Close" title="Close (Esc)">×</button>
  <h3>FaceOrb on your phone</h3>
  <div id="phoneOff">
    <p class="small">Lets phones on the same Wi-Fi open FaceOrb. They still need the key in the QR code, but the connection isn't encrypted, so only turn it on at home or on other networks you trust.</p>
    <div class="row"><button class="primary" id="phoneOn">Turn on phone access</button></div>
  </div>
  <div id="phoneOnBox" hidden>
    <img class="qr" id="phoneQR" alt="QR code for the phone link">
    <ol class="small"><li>Scan this with your phone's camera.</li><li>Add it to your home screen: Share, then <b>Add to Home Screen</b> (iPhone), or ⋮, then <b>Add to Home screen</b> (Android).</li></ol>
    <p class="url" id="phoneURL"></p>
    <p class="small" id="phoneNoNet" hidden>This Mac isn't on a network right now. Connect to Wi-Fi to get a link.</p>
    <div class="row"><button class="link danger" id="phoneOffBtn">Turn off phone access</button></div>
  </div>
</div>
<div class="panel cutoffs" id="cutoffs" hidden>
  <button type="button" class="x" aria-label="Close" title="Close (Esc)">×</button>
  <div id="autoLbl"></div><input type="range" id="auto" min="30" max="90" step="1">
  <div id="revLbl" style="margin-top:10px"></div><input type="range" id="rev" min="15" max="90" step="1">
  <p class="small">Scores are how closely a face matches yours. 50% is a confident match for this model.</p>
</div>
</div>
<main id="main"></main>
<div class="lb" id="lb" hidden>
  <div class="top"><span class="name" id="lbName"></span><span class="count" id="lbCount"></span>
    <span class="choice"><button id="lbNo">Not me <kbd>R</kbd></button><button class="primary" id="lbYes">That's me <kbd>A</kbd></button></span>
    <button class="x" id="lbClose" title="Close (Esc)" aria-label="Close">×</button></div>
  <div class="stage"><button class="nav prev" id="lbPrev" title="Previous (←)" aria-label="Previous photo">‹</button>
    <div class="frame" id="lbFrame"><img id="lbImg" alt=""></div>
    <button class="nav next" id="lbNext" title="Next (→)" aria-label="Next photo">›</button></div>
  <div class="foot">Yellow is the face FaceOrb thinks is you. Click a different face if it picked the wrong one. <kbd>←</kbd> <kbd>→</kbd> to browse, <kbd>Esc</kbd> to close.</div>
</div>
<div class="toast" id="toast" hidden></div>
<script>
"use strict";
const $ = s => document.querySelector(s);
const TITLES = {review:"Needs review", mine:"My photos", others:"Everyone else"};
// Phones and tablets: tap a photo to open it, swipe to browse.
const touch = matchMedia("(hover: none)").matches;
// Opened from another device (phone access) rather than this Mac's own browser.
const remote = !["127.0.0.1", "localhost"].includes(location.hostname);
// sel: the photo keys act from (and Shift-click ranges start at); picked: every selected photo.
let picked = new Set();
let S = null, etag = "", stateSeq = 0, stateShown = 0, gridKey = null, tab = "review", sel = null, people = null, lbId = null, toastTimer = 0;

async function api(path, body) {
  const opts = body === undefined ? {} : {method:"POST", headers:{"X-FaceOrb":"1","Content-Type":"application/json"},
    body: body instanceof Blob ? body : JSON.stringify(body)};
  const r = await fetch(path, opts);
  if (r.status === 403) { location.reload(); throw new Error("locked"); }
  const ct = r.headers.get("Content-Type") || "";
  const data = ct.includes("json") ? await r.json() : await r.text();
  if (body !== undefined && data && data.message) toast(data.message, !data.ok);
  return data;
}
function toast(msg, isErr) {
  const t = $("#toast"); t.textContent = msg; t.className = "toast" + (isErr ? " err" : ""); t.hidden = false;
  clearTimeout(toastTimer); toastTimer = setTimeout(() => t.hidden = true, 3500);
}
const esc = s => String(s).replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const pct = s => s < 0 ? "no face" : Math.round(Math.max(0, s) * 100) + "%";
const img = (id, px) => "/img?id=" + encodeURIComponent(id) + "&px=" + px;
// One face in a circle. The Mac app sends it cropped (/face); a server that can't crop images
// sends the whole photo, which cropFace() then scales so the face fills the circle.
function faceImg(photoID, faceID, box, px, d, wholePx) {
  const at = ' loading="lazy" decoding="async" alt="" ';
  if (S.faceCrops && faceID) return '<img class="crop"' + at + 'src="/face?id=' + encodeURIComponent(photoID) + "&face=" + encodeURIComponent(faceID) + "&px=" + px + '">';
  return "<img" + at + 'data-d="' + d + "\" data-box='" + JSON.stringify(box) + "' src=\"" + img(photoID, wholePx) + '">';
}
function cropFaces() {
  document.querySelectorAll("#main img[data-box]").forEach(im => im.complete ? cropFace(im) : im.addEventListener("load", () => cropFace(im)));
}
const isGridTab = () => tab !== "people" && tab !== "privacy";
// Before enrolment every photo tab shows the people picker instead.
const shown = () => (!S.enrolled && S.stats.photos && !["privacy","people"].includes(tab)) ? "people" : tab;
const inTab = () => S ? S.photos.filter(p => p.bucket === tab) : [];

// Asks for the state with the tag of the copy we have: when nothing changed the answer is an
// empty 304, so there is nothing to parse and nothing to redraw.
async function refresh(force) {
  const seq = ++stateSeq;
  const r = await fetch("/api/state", {cache: "no-store", headers: etag ? {"If-None-Match": etag} : {}});
  if (r.status === 403) { location.reload(); throw new Error("locked"); }
  if (seq < stateShown) return;   // a later request already answered
  if (r.status === 304) { stateShown = seq; if (force && S) render(); return; }
  if (!r.ok) throw new Error("state " + r.status);
  const next = await r.json();
  if (seq < stateShown) return;
  stateShown = seq;
  etag = r.headers.get("ETag") || "";
  if (S && S.stats.faces !== next.stats.faces) people = null;
  S = next;
  render();
}

function render() {
  $("#orb").classList.toggle("busy", S.busy);
  const n = S.stats.photos;
  $("#status").innerHTML = S.busy ? esc(S.activity)
    : S.error ? '<span class="err">' + esc(S.error) + "</span>"
    : !n ? "Paste an album link or upload photos to start."
    : !S.enrolled ? n + " photos scanned. Show FaceOrb who you are."
    : (S.counts.review || 0) ? (S.counts.review) + " photos need a quick yes or no."
    : "All sorted. " + (S.counts.mine || 0) + " photos of you.";
  $("#bar").hidden = S.fraction == null; $("#bar i").style.width = ((S.fraction || 0) * 100) + "%";
  $("#stop").hidden = !S.busy; $("#importBtn").disabled = S.busy;
  for (const b of ["review","mine","others"]) $("#n-" + b).textContent = S.counts[b] || 0;
  document.querySelectorAll("nav [data-tab]").forEach(b => b.classList.toggle("on", b.dataset.tab === shown()));
  $("#saveBtn").disabled = !(S.counts.mine);
  $("#phoneOff").hidden = !!S.phone; $("#phoneOnBox").hidden = !S.phone;
  if (S.phone) {
    $("#phoneURL").textContent = S.phone.url || ""; $("#phoneNoNet").hidden = !!S.phone.url; $("#phoneQR").hidden = !S.phone.url;
    // Reload the QR only when the link changes (e.g. on another Wi-Fi network).
    if (S.phone.url && $("#phoneQR").dataset.url !== S.phone.url) { $("#phoneQR").dataset.url = S.phone.url; $("#phoneQR").src = "/qr.png?u=" + encodeURIComponent(S.phone.url); }
  }
  if (S.freeDisk != null) {
    const gb = S.freeDisk / 1e9;
    $("#exFree").innerHTML = (S.lowDisk ? '<span class="err">' : "<span>") + gb.toFixed(1) + " GB free on this Mac" +
      (S.lowDisk ? ". That's too little: files may fail to save or delete until you free space.</span>" : ".</span>");
  }
  const st = S.settings;
  $("#auto").value = Math.round(st.autoThreshold * 100); $("#rev").value = Math.round(st.reviewThreshold * 100);
  $("#rev").max = $("#auto").value;
  cutoffLabels();
  if (shown() === "people") return renderPeople();
  if (tab === "privacy") return renderPrivacy();
  // The header above follows every update; the grid is rebuilt only when what it shows changed,
  // so progress ticks during a scan don't reload its images or lose the scroll position.
  if (gridSignature() !== gridKey) renderGrid();
}
function cutoffLabels() {
  const auto = $("#auto").value, rev = Math.min($("#rev").value, auto);
  $("#autoLbl").textContent = "Auto-file as mine at " + auto + "% or more";
  $("#revLbl").textContent = "Ask me between " + rev + "% and " + auto + "%";
  return {auto: auto / 100, review: rev / 100};
}
// Everything a grid of the current tab is drawn from.
function gridSignature() {
  return tab + "|" + S.faceCrops + "|" + inTab().map(p => [p.id, p.name, p.score, p.verdict || "", p.bestFace || "", p.bestBox ? Object.values(p.bestBox).join(",") : ""].join("\u0001")).join("\u0002");
}

function renderGrid() {
  const items = inTab();
  gridKey = gridSignature();
  if (!items.some(p => p.id === sel)) sel = items.length ? items[0].id : null;
  const ids = new Set(items.map(p => p.id));
  picked = new Set([...picked].filter(id => ids.has(id)));
  if (!picked.size && sel) picked.add(sel);
  const head = '<div class="toolbar"><h2>' + TITLES[tab] + '</h2><span class="hint">' + items.length + "</span>" +
    (tab === "review" && items.length && !touch ? '<span class="hint"><kbd>A</kbd> that\'s me · <kbd>R</kbd> not me · <kbd>U</kbd> undo · <kbd>Space</kbd> full size · <kbd>⌘</kbd>/<kbd>⇧</kbd>-click to pick several</span>' : "") + "</div>";
  if (!items.length) {
    renderBulk();
    const msg = {review:["Nothing to review","Every photo is filed. Lower the review cutoff to double-check more."],
      mine:["No photos of you yet","Import an album and pick yourself to get started."],
      others:["No other photos","Photos without you will show up here."]}[tab];
    $("#main").innerHTML = head + '<div class="empty"><b>' + msg[0] + "</b>" + msg[1] + "</div>";
    return;
  }
  $("#main").innerHTML = head + '<div class="grid">' + items.map(p => {
    const acts = p.verdict ? '<button class="round undo" data-act="undo" title="Undo (U)">↶</button>'
      : (tab !== "others" ? '<button class="round no" data-act="rejected" title="Not me (R)">✕</button>' : "") +
        (tab !== "mine" ? '<button class="round yes" data-act="approved" title="That\'s me (A)">✓</button>' : "");
    const badge = p.verdict === "approved" ? "✓ You" : p.verdict === "rejected" ? "✕ Not you" : pct(p.score);
    return '<div class="card b-' + tab + (p.verdict ? " v-" + p.verdict : "") + (picked.has(p.id) ? " sel" : "") + '" data-id="' + esc(p.id) + '" title="' + esc(p.name) + '">' +
      '<img loading="lazy" decoding="async" src="' + img(p.id, 400) + '" alt="">' +
      (p.bestBox && p.score >= 0 && tab !== "others" ? '<div class="inset" title="The face FaceOrb matched">' + faceImg(p.id, p.bestFace, p.bestBox, 128, 64, 1600) + "</div>" : "") +
      '<div class="meta"><span class="badge">' + badge + '</span><span class="acts">' + acts + "</span></div></div>";
  }).join("") + "</div>";
  cropFaces();
  renderBulk();
}

// Multi-select: marks the picked cards and shows the bulk bar when more than one is picked.
function syncPicked() {
  document.querySelectorAll(".card").forEach(c => c.classList.toggle("sel", picked.has(c.dataset.id)));
  renderBulk();
}
function renderBulk() {
  let bar = $("#bulk");
  const show = picked.size > 1 && isGridTab();
  document.body.classList.toggle("multi", show);
  if (!show) { if (bar) bar.remove(); return; }
  if (!bar) { bar = document.createElement("div"); bar.id = "bulk"; bar.className = "bulk"; document.body.appendChild(bar); }
  const anyDecided = S && S.photos.some(p => picked.has(p.id) && p.verdict);
  bar.innerHTML = "<b>" + picked.size + " selected</b>" +
    '<button class="link" data-bulk="clear" title="Keep one selected (Esc)">Deselect</button>' +
    (anyDecided ? '<button data-bulk="undo" title="Undo (U)">↶ Undo</button>' : "") +
    '<button class="no" data-bulk="rejected" title="Not me (R)">✕ Not me</button>' +
    '<button class="yes" data-bulk="approved" title="That\'s me (A)">✓ That\'s me</button>';
}
document.addEventListener("click", e => {
  const b = e.target.closest("[data-bulk]"); if (!b) return;
  const a = b.dataset.bulk;
  if (a === "clear") { picked = new Set(sel ? [sel] : []); syncPicked(); }
  else if (a === "undo") undoMany();
  else decideMany(a);
});
async function decideMany(verdict) {
  const order = inTab().map(p => p.id), chosen = order.filter(id => picked.has(id));
  if (!chosen.length) return;
  if (chosen.length === 1) return decide(chosen[0], verdict);
  await api("/api/decide-many", {photoIDs: chosen, verdict});
  await refresh(true);
  selectAfter(order, order.indexOf(chosen[chosen.length - 1]));
}
// After a decision: select the next photo still in the tab (or the last one left). The refresh
// has already redrawn the grid, so only the selection marks change.
function selectAfter(order, i) {
  const left = new Set(inTab().map(p => p.id));
  sel = order.slice(i + 1).find(x => left.has(x)) || [...left].pop() || null;
  picked = new Set(sel ? [sel] : []);
  if (isGridTab()) syncPicked();
  scrollToSel();
}
async function undoMany() {
  const chosen = [...picked];
  if (chosen.length === 1) return undo(chosen[0]);
  await api("/api/undo-many", {photoIDs: chosen});
  refresh(true);
}

async function renderPeople() {
  gridKey = null;
  const head = '<div class="toolbar"><h2>Which one is you?</h2></div>' +
    '<p class="hint" style="max-width:640px">FaceOrb grouped the faces it found into people. Click yours, or add 3 to 5 selfies instead. Only a 128-number face signature is kept, never the selfie.</p>' +
    '<div class="row"><button type="button" id="selfieBtn">Add selfies…</button>' +
    '<input type="file" id="selfies" accept="image/*" multiple hidden>' +
    (S.enrolled ? '<button class="danger" id="startOver">Start over</button>' : "") + "</div>" +
    (S.stats.pending ? '<p class="hint">Still scanning ' + S.stats.pending + " photos. More people will appear.</p>" : "");
  if (!people) { $("#main").innerHTML = head + '<p class="hint">Grouping faces…</p>'; people = await api("/api/people"); }
  if (shown() !== "people") return;
  $("#main").innerHTML = head + (people.length ? '<div class="people">' + people.map(p =>
    '<button class="person' + (p.picked ? " picked" : "") + '" data-person="' + esc(p.id) + '"><div class="face">' +
    faceImg(p.photoID, p.id, p.box, 208, 104, 900) + '</div><span class="small">In ' + p.photoCount + " photos</span></button>"
  ).join("") + "</div>" : '<div class="empty"><b>No people yet</b>Import an album first.</div>');
  cropFaces();
  $("#selfieBtn").onclick = () => $("#selfies").click();
  $("#selfies").onchange = async e => {
    for (const f of e.target.files) await api("/api/selfie", f);
    await refresh(true);
  };
  if ($("#startOver")) $("#startOver").onclick = async () => { await api("/api/forget-me", {}); people = null; refresh(true); };
}

// Show just the face: scale the photo so the padded face box fills the circle.
function cropFace(im) {
  const b = JSON.parse(im.dataset.box), W = im.naturalWidth, H = im.naturalHeight, D = im.parentNode.clientWidth || +im.dataset.d;
  const side = Math.max(b.width * W, b.height * H) * 1.7, k = D / side;
  im.style.width = W * k + "px"; im.style.height = H * k + "px";
  im.style.left = -((b.x + b.width / 2) * W - side / 2) * k + "px";
  im.style.top = -((b.y + b.height / 2) * H - side / 2) * k + "px";
}

function renderPrivacy() {
  gridKey = null;
  const s = S.stats;
  $("#main").innerHTML =
    '<div class="panel"><h3>What FaceOrb keeps</h3><div class="stats">' +
    [["Photos",s.photos],["Faces found",s.faces],["Face signatures",s.signatures],["Your reference faces",s.references]]
      .map(([k,v]) => '<div class="stat"><b>' + v + "</b>" + k + "</div>").join("") + "</div>" +
    '<p class="small">Face detection (Apple Vision) and recognition (SFace) run on your Mac. ' +
    (S.phone ? "Phone access is on: phones on the same network can open this page with the key in the QR code. "
             : "This page is served only to your Mac (127.0.0.1) and needs the key from the menu bar. ") +
    "Nothing is uploaded.</p></div>" +
    '<div class="panel"><h3>Other people\'s faces</h3><label class="row"><input type="checkbox" id="autoForget"' +
    (S.settings.forgetBystandersAutomatically ? " checked" : "") + "> Forget other people's faces after each scan</label>" +
    '<div class="row"><button id="forgetOthers"' + (S.enrolled ? "" : " disabled") + ">Forget other people's faces now</button></div>" +
    '<p class="small">Keeps signatures only for faces that might be you.</p></div>' +
    '<div class="panel"><h3>Reset</h3><div class="row"><button id="forgetMe">Forget my face and decisions</button></div>' +
    '<div class="row" id="clearRow"><button id="clearAsk"' + (s.photos && !S.busy ? "" : " disabled") + '>Clear all photos and start over…</button></div>' +
    '<div class="row" id="delRow"><button class="danger" id="delAsk">Delete all FaceOrb data…</button></div></div>';
  $("#autoForget").onchange = e => api("/api/autoforget", {on: e.target.checked}).then(() => refresh());
  $("#forgetOthers").onclick = () => api("/api/forget-others", {}).then(() => refresh());
  $("#forgetMe").onclick = () => api("/api/forget-me", {}).then(() => { people = null; refresh(); });
  $("#clearAsk").onclick = () => {
    $("#clearRow").innerHTML = "<span>Remove all " + s.photos + " photos, their faces and decisions? FaceOrb keeps your face.</span>" +
      '<button id="clearNo">Cancel</button><button class="danger" id="clearYes">Clear photos</button>';
    $("#clearNo").onclick = renderPrivacy;
    $("#clearYes").onclick = () => api("/api/clear-photos", {confirm: true, keepMe: true}).then(() => { people = null; refresh(true); });
  };
  $("#delAsk").onclick = () => {
    $("#delRow").innerHTML = "<span>Delete every photo copy, face signature and decision?</span>" +
      '<button id="delNo">Cancel</button><button class="danger" id="delYes">Delete</button>';
    $("#delNo").onclick = renderPrivacy;
    $("#delYes").onclick = () => api("/api/delete-all", {confirm: true}).then(() => { people = null; refresh(true); });
  };
}

async function decide(id, verdict, faceID) {
  const order = inTab().map(p => p.id), i = order.indexOf(id);
  await api("/api/decide", {photoID: id, verdict, faceID: faceID || null});
  await refresh(true);
  selectAfter(order, i);
  // In the full-size view, move on to the next photo instead of closing.
  if (lbId === id) { if (sel) openLightbox(sel); else closeLightbox(); }
}
// One decision at a time from the full-size view, so fast key presses can't skip photos.
let lbBusy = false;
async function lbDecide(verdict, faceID) {
  if (!lbId || lbBusy) return;
  lbBusy = true;
  try { await decide(lbId, verdict, faceID); } finally { lbBusy = false; }
}
async function undo(id) { await api("/api/undo", {photoID: id}); refresh(true); }
function scrollToSel() { const el = sel && document.querySelector('.card[data-id="' + CSS.escape(sel) + '"]'); if (el) el.scrollIntoView({block:"nearest"}); }

async function openLightbox(id) {
  const p = S.photos.find(x => x.id === id); if (!p) return;
  lbId = id;
  const items = inTab().map(x => x.id), i = items.indexOf(id);
  $("#lbName").textContent = p.name + " · " + pct(p.score);
  $("#lbCount").textContent = i >= 0 ? (i + 1) + " of " + items.length : "";
  $("#lbPrev").disabled = i <= 0; $("#lbNext").disabled = i < 0 || i >= items.length - 1;
  $("#lbImg").src = img(id, 1600);
  $("#lbFrame").querySelectorAll(".box").forEach(b => b.remove());
  $("#lb").hidden = false;
  const faces = await api("/api/photo?id=" + encodeURIComponent(id));
  if (lbId !== id) return;   // moved on while the faces loaded
  for (const f of faces) {
    const d = document.createElement("div");
    d.className = "box" + (f.id === p.bestFace ? " best" : ""); d.title = "This is me";
    Object.assign(d.style, {left: f.box.x * 100 + "%", top: f.box.y * 100 + "%", width: f.box.width * 100 + "%", height: f.box.height * 100 + "%"});
    d.onclick = () => lbDecide("approved", f.id);
    $("#lbFrame").appendChild(d);
  }
}
function closeLightbox() { $("#lb").hidden = true; lbId = null; scrollToSel(); }
// Browse the current tab; the grid behind follows, so closing lands on the last photo viewed.
function lbStep(d) {
  const items = inTab().map(x => x.id), i = items.indexOf(lbId), next = items[i + d];
  if (i < 0 || !next) return;
  sel = next; picked = new Set([next]); syncPicked();
  openLightbox(next);
}

// Events
$("#nav").addEventListener("click", e => {
  const b = e.target.closest("[data-tab]"); if (!b) return;
  tab = b.dataset.tab; sel = null; picked = new Set(); render(); scrollTo(0, 0);
});
$("#main").addEventListener("click", e => {
  const act = e.target.closest("[data-act]"), card = e.target.closest(".card"), person = e.target.closest("[data-person]");
  if (person) { api("/api/enroll", {clusterID: person.dataset.person}).then(() => { people = null; tab = "review"; refresh(true); }); return; }
  if (!card) return;
  const id = card.dataset.id;
  if (act) { act.dataset.act === "undo" ? undo(id) : decide(id, act.dataset.act); return; }
  // On touch screens a tap opens the photo; while several are picked, taps add and remove.
  if (touch && picked.size <= 1) { sel = id; picked = new Set([id]); syncPicked(); openLightbox(id); return; }
  if (e.metaKey || e.ctrlKey || touch) { picked.has(id) ? picked.delete(id) : picked.add(id); sel = id; }
  else if (e.shiftKey && sel) {
    const order = inTab().map(p => p.id), i = order.indexOf(sel), j = order.indexOf(id);
    if (i >= 0 && j >= 0) order.slice(Math.min(i, j), Math.max(i, j) + 1).forEach(x => picked.add(x));
  } else { sel = id; picked = new Set([id]); }
  syncPicked();
});
// Shift-click shouldn't select page text.
$("#main").addEventListener("mousedown", e => { if (e.shiftKey && e.target.closest(".card")) e.preventDefault(); });
$("#main").addEventListener("dblclick", e => { const c = e.target.closest(".card"); if (c) openLightbox(c.dataset.id); });
$("#lbYes").onclick = () => lbDecide("approved");
$("#lbNo").onclick = () => lbDecide("rejected");
$("#lbClose").onclick = closeLightbox;
$("#lbPrev").onclick = () => lbStep(-1);
$("#lbNext").onclick = () => lbStep(1);
$("#lb").addEventListener("click", e => { if (e.target.classList.contains("stage")) closeLightbox(); });
// Swipe left or right to browse, down to close.
let swipe = null;
$("#lb").addEventListener("touchstart", e => { swipe = e.touches.length === 1 ? {x: e.touches[0].clientX, y: e.touches[0].clientY} : null; }, {passive: true});
$("#lb").addEventListener("touchend", e => {
  if (!swipe) return;
  const dx = e.changedTouches[0].clientX - swipe.x, dy = e.changedTouches[0].clientY - swipe.y; swipe = null;
  if (Math.abs(dx) > 50 && Math.abs(dx) > Math.abs(dy) * 1.5) lbStep(dx < 0 ? 1 : -1);
  else if (dy > 90 && dy > Math.abs(dx) * 1.5) closeLightbox();
});
document.addEventListener("keydown", e => {
  if (e.key === "Escape" && !lbId && closePanels()) { e.preventDefault(); return; }
  if (e.target.tagName === "INPUT") return;
  const k = e.key.toLowerCase();
  if ((e.metaKey || e.ctrlKey) && k === "a" && !lbId && isGridTab()) {
    e.preventDefault(); picked = new Set(inTab().map(p => p.id)); syncPicked(); return;
  }
  if (e.metaKey || e.ctrlKey || e.altKey) return;
  if (lbId) {
    if (k === "escape" || k === " ") { e.preventDefault(); closeLightbox(); }
    else if (k === "arrowright" || k === "arrowleft") { e.preventDefault(); lbStep(k === "arrowright" ? 1 : -1); }
    else if (k === "a" || k === "y") $("#lbYes").click();
    else if (k === "r" || k === "n") $("#lbNo").click();
    return;
  }
  if (!sel || !isGridTab()) return;
  const items = inTab().map(p => p.id), i = items.indexOf(sel);
  if (k === "escape" && picked.size > 1) { picked = new Set([sel]); syncPicked(); }
  else if (k === "a" || k === "y") decideMany("approved");
  else if (k === "r" || k === "n") decideMany("rejected");
  else if (k === "u") undoMany();
  else if (k === " " || k === "enter") { e.preventDefault(); openLightbox(sel); }
  else if (k === "arrowright" || k === "arrowleft") {
    e.preventDefault(); sel = items[Math.min(Math.max(i + (k === "arrowright" ? 1 : -1), 0), items.length - 1)]; picked = new Set([sel]); syncPicked(); scrollToSel();
  }
});
$("#importForm").onsubmit = async e => {
  e.preventDefault(); const link = $("#link").value.trim(); if (!link) return;
  await api("/api/import", {link}); $("#link").value = ""; refresh(true);
};
$("#folderBtn").onclick = () => { $("#importForm").hidden = true; $("#folderForm").hidden = false; $("#folder").focus(); };
$("#folderCancel").onclick = () => { $("#importForm").hidden = false; $("#folderForm").hidden = true; };
$("#folderForm").onsubmit = async e => {
  e.preventDefault(); const path = $("#folder").value.trim(); if (!path) return;
  await api("/api/import-folder", {path}); $("#folderCancel").click(); refresh(true);
};
$("#stop").onclick = () => api("/api/cancel", {}).then(() => refresh());

// Uploads: photos or .zip files from the device (photo library, Files, iCloud Drive, Google Drive),
// a whole folder in desktop browsers, or files and folders dropped anywhere on the page.
// Each file is its own request; the Mac copies them into one new album, then scans it.
const canPickFolder = !touch && "webkitdirectory" in document.createElement("input");
$("#upFolderBtn").hidden = !canPickFolder;
$("#folderBtn").hidden = remote;   // a path on the Mac means little on a phone
$("#phoneBtn").hidden = remote;    // phone access is set up from the Mac
$("#upHint").textContent = touch
  ? " From Photos, Files, iCloud Drive or Google Drive. A whole folder? Compress it in Files, then upload the .zip."
  : " Photos or .zip files from this computer, iCloud Drive or Google Drive. Or drop them, or a folder, anywhere here.";
$("#upBtn").onclick = () => $("#upFiles").click();
$("#upFolderBtn").onclick = () => $("#upFolder").click();
$("#upFiles").onchange = e => { const f = [...e.target.files]; e.target.value = ""; upload(f); };
$("#upFolder").onchange = e => {
  const f = [...e.target.files]; e.target.value = "";
  upload(f, f.length && f[0].webkitRelativePath ? f[0].webkitRelativePath.split("/")[0] : "");
};
const UPLOADABLE = /\.(jpe?g|png|heic|heif|webp|tiff?|zip)$/i;
let uploading = false;
async function upload(files, title) {
  files = files.filter(f => UPLOADABLE.test(f.name) || f.type.startsWith("image/") || f.type.includes("zip"));
  if (!files.length) return toast("Choose photos or .zip files.", true);
  if (uploading) return toast("Still uploading the last ones.", true);
  uploading = true; $("#upBtn").disabled = true;
  const batch = Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  title = title || (files.length === 1 ? files[0].name.replace(/\.[^.]+$/, "") : "Uploaded " + new Date().toLocaleDateString());
  let next = 0, done = 0, failed = 0, firstError = "";
  const show = () => {
    $("#upTitle").textContent = "Uploading " + done + " of " + files.length + "…";
    $("#upBar").hidden = false; $("#upBar i").style.width = (done / files.length * 100) + "%";
  };
  async function worker() {
    while (next < files.length) {
      const f = files[next++];
      try {
        const r = await fetch("/api/upload?batch=" + batch + "&name=" + encodeURIComponent(f.name) + "&title=" + encodeURIComponent(title),
          {method: "POST", headers: {"X-FaceOrb": "1"}, body: f});
        if (r.status === 403) { location.reload(); return; }
        const d = await r.json().catch(() => ({ok: false}));
        if (!d.ok) { failed++; firstError = firstError || d.message || ""; }
      } catch (e) { failed++; }
      done++; show();
    }
  }
  show();
  try {
    await Promise.all([worker(), worker(), worker()]);
    if (failed < files.length) await api("/api/upload-done", {batch});
    if (failed) toast(failed + " of " + files.length + " couldn't be added" + (firstError ? ": " + firstError : "."), true);
  } finally {
    uploading = false; $("#upBtn").disabled = false;
    $("#upTitle").textContent = "Upload photos"; $("#upBar").hidden = true;
    refresh(true);
  }
}
// Files and whole folders dropped on the page (desktop browsers).
async function droppedFiles(dt) {
  const entries = [...dt.items].map(i => i.webkitGetAsEntry ? i.webkitGetAsEntry() : null).filter(Boolean);
  if (!entries.length) return {files: [...dt.files], title: ""};
  const files = [];
  async function walk(e) {
    if (e.isFile) { try { files.push(await new Promise((ok, no) => e.file(ok, no))); } catch (_) {} return; }
    const reader = e.createReader();
    for (;;) {
      const batch = await new Promise((ok, no) => reader.readEntries(ok, no));
      if (!batch.length) break;
      for (const c of batch) await walk(c);
    }
  }
  for (const e of entries) await walk(e);
  return {files, title: entries.length === 1 && entries[0].isDirectory ? entries[0].name : ""};
}
let dragDepth = 0;
const hasFiles = e => e.dataTransfer && [...e.dataTransfer.types].includes("Files");
document.addEventListener("dragenter", e => { if (hasFiles(e)) { dragDepth++; $("#drop").classList.add("over"); } });
document.addEventListener("dragleave", e => { if (hasFiles(e) && --dragDepth <= 0) { dragDepth = 0; $("#drop").classList.remove("over"); } });
document.addEventListener("dragover", e => { if (hasFiles(e)) e.preventDefault(); });
document.addEventListener("drop", async e => {
  if (!hasFiles(e)) return;
  e.preventDefault(); dragDepth = 0; $("#drop").classList.remove("over");
  const {files, title} = await droppedFiles(e.dataTransfer);
  upload(files, title);
});
$("#csvBtn").onclick = () => { location.href = "/export.csv"; };
// The Cutoffs and Save panels drop down under the tab bar; the tab button, ×, Esc or a click elsewhere closes them.
function closePanels() {
  const open = !$("#cutoffs").hidden || !$("#savePanel").hidden || !$("#phonePanel").hidden;
  $("#cutoffs").hidden = $("#savePanel").hidden = $("#phonePanel").hidden = true;
  return open;
}
function togglePanel(id) { const show = $(id).hidden; closePanels(); $(id).hidden = !show; }
for (const x of document.querySelectorAll(".cutoffs .x")) x.onclick = closePanels;
document.addEventListener("mousedown", e => {
  if (!e.target.closest(".cutoffs, #cutBtn, #saveBtn, #phoneBtn")) closePanels();
});
$("#saveBtn").onclick = () => togglePanel("#savePanel");
const lossy = () => ["jpeg","heic"].includes($("#exFormat").value);
$("#exFormat").onchange = () => { $("#exQRow").hidden = !lossy(); };
$("#exQuality").oninput = () => { $("#exQVal").textContent = $("#exQuality").value + "%"; };
$("#exQRow").hidden = true;
$("#exGo").onclick = async () => {
  const options = {format: $("#exFormat").value, quality: $("#exQuality").value / 100, scope: $("#exScope").value,
    naming: $("#exNaming").value, subfolder: $("#exSub").value, maxPixel: +$("#exSize").value || 0};
  await api("/api/export", {folder: $("#exFolder").value.trim(), options});
  $("#savePanel").hidden = true; refresh(true);
};
$("#exUndo").onclick = () => api("/api/delete-last-export", {}).then(() => refresh());
$("#cutBtn").onclick = () => togglePanel("#cutoffs");
$("#phoneBtn").onclick = () => togglePanel("#phonePanel");
$("#phoneOn").onclick = () => api("/api/phone-access", {on: true}).then(() => refresh(true));
$("#phoneOffBtn").onclick = () => api("/api/phone-access", {on: false}).then(() => refresh(true));
let cutTimer = 0;
for (const id of ["#auto", "#rev"]) $(id).oninput = () => {
  const cutoffs = cutoffLabels();
  clearTimeout(cutTimer);
  cutTimer = setTimeout(() => api("/api/thresholds", cutoffs).then(() => refresh()), 250);
};

// Persist the key locally so reopening a Home Screen PWA re-authenticates seamlessly if the cookie was cleared.
try { localStorage.setItem("faceorb_token", "{{TOKEN}}"); } catch (e) {}
if ("serviceWorker" in navigator) navigator.serviceWorker.register("/sw.js").catch(() => {});
let installPrompt = null;
window.addEventListener("beforeinstallprompt", e => {
  e.preventDefault();
  installPrompt = e;
  $("#installBtn").hidden = false;
});
window.addEventListener("appinstalled", () => {
  installPrompt = null;
  $("#installBtn").hidden = true;
});
$("#installBtn").onclick = async () => {
  if (!installPrompt) return;
  installPrompt.prompt();
  await installPrompt.userChoice;
  installPrompt = null;
  $("#installBtn").hidden = true;
};

// Stay in sync with the menu bar app (decisions made there show up here). A tab nobody is
// looking at stops asking, and catches up as soon as it is shown again.
let polling = false, pollTimer = 0;
async function poll() {
  clearTimeout(pollTimer);
  if (polling || document.hidden) return;
  polling = true;
  try { await refresh(); } catch (e) {}
  polling = false;
  pollTimer = setTimeout(poll, S && S.busy ? 1200 : 4000);
}
document.addEventListener("visibilitychange", poll);
poll();
</script>
</body>
</html>
"""#
}
