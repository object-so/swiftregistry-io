// Runs before paint; content stays readable even when scripting or storage is unavailable.
export const HERO_MOTION_INIT = `(function(){
  if(!/^\\/(ko|en|ja)\\/?$/.test(location.pathname))return;
  if(typeof window.matchMedia!=='function')return;
  var root=document.documentElement,query=window.matchMedia('(prefers-reduced-motion: reduce)');
  try{if(query.matches||sessionStorage.getItem('sr-hero-seen'))return;sessionStorage.setItem('sr-hero-seen','1');}catch(e){return;}
  var timer;
  function finish(){root.removeAttribute('data-hero-motion');clearTimeout(timer);query.removeEventListener('change',finish);document.removeEventListener('pointerdown',finish,true);document.removeEventListener('keydown',finish,true);document.removeEventListener('visibilitychange',finish);}
  root.setAttribute('data-hero-motion','intro');
  query.addEventListener('change',finish);document.addEventListener('pointerdown',finish,true);document.addEventListener('keydown',finish,true);document.addEventListener('visibilitychange',finish);
  timer=setTimeout(finish,1200);
})();`;
