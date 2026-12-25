export function guide(points,mode,width,height) {
  const visible = i => points?.[i] && points[i].visibility>.65 && points[i].x>.02 && points[i].x<.98 && points[i].y>.02 && points[i].y<.98;
  const side = [[11,23,25,27],[12,24,26,28]].find(ids=>ids.every(visible));
  if(!side)return 'Recule légèrement pour montrer épaules, hanches, genoux et chevilles.';
  const [s,h,k,a]=side.map(i=>[points[i].x*width,points[i].y*height]);
  const dist=(p,q)=>Math.hypot(p[0]-q[0],p[1]-q[1]);
  if(Math.min(dist(h,s),dist(h,k),dist(k,a))<height*.055)return 'Place-toi de profil et rapproche-toi un peu.';
  if(visible(11)&&visible(12)&&Math.abs(points[11].x-points[12].x)*width>dist(h,s)*.56)return 'Tourne-toi de profil.';
  const lean=Math.atan2(Math.abs(h[0]-s[0]),h[1]-s[1])*180/Math.PI;
  const knee=Math.acos(Math.max(-1,Math.min(1,(dist(h,k)**2+dist(k,a)**2-dist(h,a)**2)/(2*dist(h,k)*dist(k,a)))))*180/Math.PI;
  if(mode==='seat')return knee<100 && lean<24?'Assise repérée.':'Assieds-toi de profil, buste droit si possible.';
  if(knee<130)return 'Vérifie la position des jambes et le cadrage.';
  if(mode==='bow')return lean<70?'Le buste paraît encore relevé.':lean>110?'Le buste semble trop bas.':'Inclinaison repérée.';
  return lean>18?'Le buste semble penché.':'Position debout repérée.';
}
