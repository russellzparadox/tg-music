function esc(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
}

export function renderPage(env) {
  const address = esc(env.ADDRESS || '');
  const minUsd = esc(env.MIN_USD || '2');
  const eth = esc(env.ETH_CONFIRMATIONS || '12');
  const bsc = esc(env.BSC_CONFIRMATIONS || '15');
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>TG Music supporter code</title>
<style>
:root{--bg:#f7f7f9;--card:#fff;--text:#16161a;--muted:#5f6068;--line:#dcdce3;--accent:#2563eb;--accent-text:#fff;--ok:#146c2e;--err:#b3261e}
@media (prefers-color-scheme:dark){:root{--bg:#101014;--card:#1b1b21;--text:#ececf1;--muted:#a0a0ab;--line:#33333c;--accent:#6ea0ff;--accent-text:#0b1220;--ok:#6fdc8c;--err:#ff8a80}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--text);font:16px/1.5 system-ui,-apple-system,Segoe UI,Roboto,sans-serif}
main{max-width:560px;margin:0 auto;padding:20px 16px 48px}
h1{font-size:1.5rem;margin:8px 0}
h2{font-size:1.1rem;margin:0 0 8px}
p{margin:0 0 12px}
.muted{color:var(--muted)}
.card{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:16px;margin:16px 0}
.addr{font-family:ui-monospace,Menlo,Consolas,monospace;font-size:.9rem;word-break:break-all;background:var(--bg);border:1px solid var(--line);border-radius:10px;padding:10px}
ul{padding-left:20px;margin:0 0 12px}
label{display:block;font-weight:600;margin:12px 0 4px}
select,input{width:100%;font:inherit;color:var(--text);background:var(--bg);border:1px solid var(--line);border-radius:10px;padding:12px}
button{font:inherit;font-weight:600;border:0;border-radius:10px;padding:12px 16px;background:var(--accent);color:var(--accent-text);cursor:pointer}
button.alt{background:transparent;color:var(--accent);border:1px solid var(--line);margin-top:8px}
button:disabled{opacity:.6;cursor:default}
#out{margin-top:16px}
.err{color:var(--err)}
.ok{color:var(--ok)}
.code{font-family:ui-monospace,Menlo,Consolas,monospace;font-size:.8rem;word-break:break-all;background:var(--bg);border:1px solid var(--line);border-radius:10px;padding:10px;user-select:all}
</style>
</head>
<body>
<main>
<h1>TG Music supporter code</h1>
<p class="muted">TG Music is free. Donations keep it free and turn the ads off.</p>

<section class="card">
<h2>1. Donate</h2>
<p>Send <b>USDT</b> or <b>USDC</b> (at least ${minUsd} USD) to this address on one of these networks:</p>
<ul>
<li><b>BNB Smart Chain (BEP20)</b>: USDT or USDC</li>
<li><b>Ethereum (ERC20)</b>: USDT or USDC</li>
</ul>
<div class="addr" id="addr">${address}</div>
<button class="alt" id="copy" type="button">Copy address</button>
<p class="muted" style="margin-top:12px">Use exactly the network shown. Other networks or other coins lose the money and cannot give a code.</p>
</section>

<section class="card">
<h2>2. Get your code</h2>
<p>After your transaction has ${bsc} confirmations on BNB Smart Chain or ${eth} on Ethereum (a few minutes), paste its transaction hash here.</p>
<form id="f">
<label for="chain">Network</label>
<select id="chain">
<option value="bsc">BNB Smart Chain (BEP20)</option>
<option value="eth">Ethereum (ERC20)</option>
</select>
<label for="tx">Transaction hash</label>
<input id="tx" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="0x..." required>
<p style="margin-top:12px"><button id="go" type="submit">Get my code</button></p>
</form>
<div id="out" role="status" aria-live="polite"></div>
</section>

<p class="muted">Then open TG Music, go to Settings, Remove ads, Support the app, and paste the code. The same transaction always gives the same code.</p>
</main>
<script>
(function(){
var $=function(id){return document.getElementById(id)};
$('copy').onclick=function(){
  var t=$('addr').textContent;
  (navigator.clipboard?navigator.clipboard.writeText(t):Promise.reject()).then(function(){$('copy').textContent='Copied'},function(){
    var r=document.createRange();r.selectNodeContents($('addr'));var s=getSelection();s.removeAllRanges();s.addRange(r);
  });
};
$('f').onsubmit=function(e){
  e.preventDefault();
  var out=$('out'),go=$('go');
  out.className='';out.textContent='Checking...';go.disabled=true;
  fetch('/api/claim',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({chain:$('chain').value,txHash:$('tx').value.trim()})})
  .then(function(r){return r.json()})
  .then(function(j){
    out.textContent='';
    if(j.ok){
      var p=document.createElement('p');p.className='ok';p.textContent='Thank you! Your supporter code:';
      var c=document.createElement('div');c.className='code';c.textContent=j.code;
      var b=document.createElement('button');b.type='button';b.className='alt';b.textContent='Copy code';
      b.onclick=function(){if(navigator.clipboard)navigator.clipboard.writeText(j.code).then(function(){b.textContent='Copied'})};
      out.append(p,c,b);
    }else{
      out.className='err';out.textContent=j.message||'Something went wrong.';
    }
  })
  .catch(function(){out.className='err';out.textContent='Could not reach the server. Check your connection and try again.'})
  .then(function(){go.disabled=false});
};
})();
</script>
</body>
</html>`;
}
