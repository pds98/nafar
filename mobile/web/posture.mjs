import {guide} from './geometry.mjs';
const $=id=>document.getElementById(id), v=$('feed'), status=$('status');
let session=0,model,frame,last=0,prior='',stable=0;
function stop(message='Caméra éteinte'){
  session++;
  cancelAnimationFrame(frame);
  v.srcObject?.getTracks().forEach(track=>track.stop());
  v.srcObject=null;
  model?.close(); model=null;
  $('ok').checked=false;
  $('start').disabled=$('stop').disabled=true;
  status.textContent=message;
  stable=last=0;
}
$('ok').onchange=()=>{if(!$('ok').checked)stop();else $('start').disabled=false;};
$('stop').onclick=()=>stop();
$('back').onclick=e=>{stop();if(window.opener){e.preventDefault();window.close();}};
window.addEventListener('pagehide',()=>stop());
document.addEventListener('visibilitychange',()=>{if(document.hidden)stop();});
$('start').onclick=async()=>{
  if(!$('ok').checked||$('start').disabled)return;
  const id=++session;
  $('start').disabled=true;
  $('stop').disabled=false;
  status.textContent='Préparation du modèle…';
  try{
    const {FilesetResolver,PoseLandmarker}=await import('./pose/vision_bundle.mjs');
    const files=await FilesetResolver.forVisionTasks('/pose/wasm');
    if(id!==session)return;
    const detector=await PoseLandmarker.createFromOptions(files,{baseOptions:{modelAssetPath:'/pose/pose.task'},runningMode:'VIDEO',numPoses:1});
    if(id!==session){detector.close();return;}
    model=detector;
    const stream=await navigator.mediaDevices.getUserMedia({video:{facingMode:'user',width:{ideal:640}},audio:false});
    if(session!==id){stream.getTracks().forEach(t=>t.stop());return;}
    v.srcObject=stream;
    await v.play();
    function update(t){
      if(id!==session)return;
      try{
        if(t-last>160 && v.readyState>=2){
          last=t;
          const data=model.detectForVideo(v,t);
          const text=guide(data.landmarks[0],$('mode').value,v.videoWidth,v.videoHeight);
          stable=prior===text?stable+1:1;prior=text;
          if(stable===3)status.textContent=text;
        }
        frame=requestAnimationFrame(update);
      }catch{stop('Analyse interrompue. Réessaie.');}
    }
    if(session===id){status.textContent='Recherche de la silhouette…';frame=requestAnimationFrame(update);}
  }catch(e){if(id===session)stop(e.name==='NotAllowedError'?'Autorisation refusée.':'Caméra ou modèle indisponible. Vérifie ton navigateur et la connexion.');}
};
