
/* ---- iOS app bridge (inert in a normal browser) ----
   When running inside the MalanlasNAV iOS app, native code owns GPS and
   voice so navigation keeps speaking with the screen locked or another
   app in front. The web UI stays the same; native fixes are fed into the
   same onPosition() the browser watchPosition used. */
(function(){
  if(!(window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.nativeNav))return;
  function post(m){try{window.webkit.messageHandlers.nativeNav.postMessage(m)}catch(e){}}
  var guidanceRoute=null;
  function sendGuidance(){
    if(!S.route)return;
    guidanceRoute=S.route;
    post({type:"startGuidance",route:{
      pts:S.route.pts,total:S.route.total,
      steps:S.route.steps.map(function(st,i){return{
        cum:S.route.stepCum[i],text:stepText(st),kind:stepKind(st),
        type:(st.maneuver&&st.maneuver.type)||"",
        modifier:(st.maneuver&&st.maneuver.modifier)||""}})
    }});
  }
  window.__nativeFix=function(f){
    S.gps={lat:f.lat,lng:f.lng,accuracy:f.accuracy,
      speed:(f.speed!=null&&f.speed>=0)?f.speed:null,
      heading:(f.heading!=null&&f.heading>=0)?f.heading:(S.gps?S.gps.heading:0),
      t:Date.now()};
    if(S.gpsDenied||S.gpsFailed||S.geoHelpShown){
      S.gpsDenied=false;S.gpsFailed=false;S.geoHelpShown=false;hideGeoHelp();
    }
    gpsPill();
    if(window.__nativeFixResolve){var r=window.__nativeFixResolve;window.__nativeFixResolve=null;r(S.gps)}
    if(S.gaugeOpen&&!S.navigating)updateGauge(S.gps);
    onPosition(S.gps,false);
  };
  speak=function(text){
    if(!S.voice)return;
    /* native engine announces turns/cameras/arrival/off-route itself */
    if(S.navigating&&!S.simulating&&/^(前方|已到達|偏離路線|新路線)/.test(String(text)))return;
    S.speechBusyUntil=Date.now()+Math.min(8000,700+String(text).length*230);
    post({type:"speak",text:String(text),interrupt:false});
  };
  speakNow=function(text){
    if(!S.voice)return;
    if(S.navigating&&!S.simulating&&/^(前方|已到達|偏離路線|新路線)/.test(String(text)))return;
    S.speechBusyUntil=Date.now()+Math.min(8000,700+String(text).length*230);
    post({type:"speak",text:String(text),interrupt:true});
  };
  announceCheck=function(){}; /* native engine does this, foreground or not */
  var origCameraAlert=updateCameraAlert;
  updateCameraAlert=function(){var v=S.voice;S.voice=false;origCameraAlert();S.voice=v};
  startGPS=function(){
    post({type:"startLocation"});
    if(S.gps)return Promise.resolve(S.gps);
    return new Promise(function(resolve,reject){
      window.__nativeFixResolve=resolve;
      setTimeout(function(){
        if(window.__nativeFixResolve===resolve){
          window.__nativeFixResolve=null;
          var e=new Error("定位逾時，請檢查定位權限（設定 → 隱私權與安全性 → 定位服務 → 開車導航）");
          e.code=3;reject(e);
        }
      },22000);
    });
  };
  stopGPS=function(){gpsPill()};
  var origEnter=enterNav;
  enterNav=function(simulate){
    origEnter(simulate);
    if(!simulate&&S.navigating)sendGuidance();
  };
  var origExit=exitNav;
  exitNav=function(){post({type:"stopGuidance"});guidanceRoute=null;origExit()};
  /* reroute in the foreground swaps S.route: hand the new one to native.
     Camera list arrives async: forward it once per route. */
  setInterval(function(){
    if(S.navigating&&!S.simulating&&S.route&&guidanceRoute&&S.route!==guidanceRoute)sendGuidance();
    if(S.camerasState==="done"&&S.camerasFor&&window.__camSentFor!==S.camerasFor){
      window.__camSentFor=S.camerasFor;
      post({type:"cameras",cameras:S.cameras.map(function(c){
        return{along:c.along,maxspeed:c.maxspeed}})});
    }
  },1500);

  window.__expiryInfo=function(days){
    if(days==null||days>2)return;
    var el=document.createElement("div");
    el.textContent=days<=0?"導航 App 簽名今天到期，請開 SideStore 按 Refresh All 刷新":
      "導航 App 簽名剩 "+days+" 天到期，記得開 SideStore 刷新";
    el.style.cssText="position:fixed;left:12px;right:12px;bottom:12px;z-index:9999;"+
      "background:#b45309;color:#fff;padding:12px 14px;border-radius:12px;"+
      "font-size:15px;text-align:center;box-shadow:0 4px 16px rgba(0,0,0,.35)";
    el.onclick=function(){el.remove()};
    document.body.appendChild(el);
  };
  post({type:"ready"});
})();
