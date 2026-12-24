// 아페라 PDF → 드릴 문제 서버
// 원장·선생님(학원 구성원)이나 운영자가 문제 PDF를 올리면 Claude가 아페라 드릴 양식 글로 바꿔 준다.
// API 키는 서버(Supabase 비밀값 ANTHROPIC_API_KEY)에만 있고, 앱에는 절대 들어가지 않는다.
// 글은 만들어지는 대로 흘려보낸다(긴 PDF도 연결이 끊기지 않게). 저장은 앱에서 선생님이 미리 보고 '넣기'를 눌러야 된다.
import {createClient} from 'npm:@supabase/supabase-js@2.49.4';
const project=Deno.env.get('SUPABASE_URL')!;
const service=JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS')||'{}')['apera2']||Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const apiKey=Deno.env.get('ANTHROPIC_API_KEY')||'';
const model=Deno.env.get('ANTHROPIC_MODEL')||'claude-sonnet-5-5';
const DAILY=+(Deno.env.get('DRILL_PDF_DAILY')||'30'); // 학원 한 곳이 하루에 만들 수 있는 횟수(요금 폭탄 방지)
const admin=createClient(project,service,{auth:{persistSession:false,autoRefreshToken:false}});
const okOrigin=(o:string)=>/^https:\/\/awnoqwe\.github\.io$/.test(o)||/^https:\/\/[a-z0-9-]+\.vercel\.app$/.test(o)||/^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(o)||(Deno.env.get('ALLOWED_ORIGINS')||'').split(',').map(s=>s.trim()).filter(Boolean).includes(o);
const headers=(req:Request)=>{const o=req.headers.get('Origin')||'';return {'Access-Control-Allow-Origin':okOrigin(o)?o:'https://awnoqwe.github.io','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Vary':'Origin'}};
// 2단계 인증까지 끝낸 로그인인지(aal2). 토큰이 진짜인지는 getUser가 먼저 확인한다.
const aal2=(t:string)=>{try{return JSON.parse(atob(t.split('.')[1].replace(/-/g,'+').replace(/_/g,'/'))).aal==='aal2'}catch{return false}};
const uuid=(x:unknown)=>typeof x==='string'&&/^[0-9a-f-]{36}$/i.test(x);
const clean=(v:unknown,n:number)=>String(v??'').replace(/[\r\n]+/g,' ').trim().slice(0,n);

const FORMAT=`출력 양식(아페라 드릴 양식). 이 양식 말고 다른 말은 한 글자도 쓰지 마세요.
- 문제와 문제 사이는 '---' 한 줄로 나눕니다.
- 문제마다 아래 칸을 이 순서로 씁니다. 칸 이름 뒤에는 반드시 ': '를 붙입니다.
  태그: 그 문제가 묻는 개념·유형을 짧게(예: 음운 변동, 화자의 정서, 이차방정식 근의 공식)
  문제: 발문(문제 문장). 원래 번호(1., 23번 등)는 빼고 씁니다.
  지문: 문제에 딸린 지문·보기·자료가 있으면 씁니다. 없으면 이 칸은 뺍니다. 시처럼 행 구분이 중요하면 '지문:' 대신 '시:'라고 씁니다.
  선택지: 다음 줄부터 한 줄에 하나씩. 정답 선택지 맨 앞에 '* '를 붙입니다(정답이 여러 개면 모두). ①② 같은 번호는 빼고 씁니다.
  해설: 왜 그 답인지 1~3문장.
- 같은 지문에 여러 문제가 딸려 있으면 문제마다 지문을 다시 씁니다.
- 수식은 $x^2+1$처럼 $로 감싸 LaTeX로 씁니다. 달러 기호 자체는 \\$로 씁니다.
- '#'으로 시작하는 줄은 앱이 읽지 않는 메모입니다.`;

function prompt(mode:string, subj:string, unit:string, grade:string, note:string){
 const unitLine=unit?`모든 문제의 단원은 '${unit}'입니다. '단원:' 칸은 쓰지 마세요.`:`문제마다 '태그:' 위에 '단원: <단원 이름>' 칸을 씁니다. 단원 이름은 교과 단원처럼 짧게(40자 안, '/' 금지), 비슷한 문제는 같은 단원 이름으로 묶습니다.`;
 const how=mode==='trigger'
 ?`이 PDF의 문제를 '트리거 드릴'로 바꿉니다. 트리거 드릴은 문제를 보고 '무엇을 떠올려야 하는지'를 고르는 연습입니다.
- 문제·지문은 원문 그대로 둡니다.
- 선택지는 원래 선택지가 아니라 '이 문제를 풀 때 떠올려야 할 개념·풀이 방법' 4~5개로 새로 만듭니다. 맞는 것(실제로 떠올려야 할 것)은 1~2개, 나머지는 그럴듯하지만 이 문제에는 맞지 않는 것으로 합니다.
- 해설에는 왜 그것을 떠올려야 하는지와 원래 문제의 정답을 함께 적습니다.`
 :`이 PDF의 문제를 원래 모습 그대로(원래 선택지 그대로) 옮깁니다.
- PDF에 정답·해설이 있으면 그것을 따릅니다. 정답이 없으면 직접 풀어서 정답을 표시하고, 해설 맨 앞에 '[AI 풀이]'라고 붙입니다.
- 선택지가 없는 서술형·단답형 문제는 정답 1개와 그럴듯한 오답 3~4개로 선택지를 만들어 객관식으로 바꾸고, 해설 맨 앞에 '[객관식으로 바꿈]'이라고 붙입니다.`;
 return `과목: ${subj} · 학년: ${grade}\n${unitLine}\n\n${how}\n
- 그림·그래프·표를 봐야만 풀 수 있는데 글로 옮길 수 없는 문제는 넣지 말고, 그 자리에 '# 건너뜀: <원래 번호>번 (까닭)' 한 줄만 씁니다. 표는 글로 옮길 수 있으면 지문에 옮겨 씁니다.
- 정답표·해설지·표지 쪽은 문제로 만들지 않습니다.
${note?`- 선생님 요청: ${note}\n`:''}
${FORMAT}`;
}

Deno.serve(async(req)=>{
 const cors=headers(req);
 const json=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers:{...cors,'Content-Type':'application/json'}});
 if(req.method==='OPTIONS')return new Response('ok',{headers:cors});
 if(req.method!=='POST')return json({error:'method_not_allowed'},405);
 if(!apiKey)return json({error:'no_api_key'},500);
 try{
  const token=(req.headers.get('Authorization')||'').replace(/^Bearer\s+/i,'');
  const {data:user,error:authError}=await admin.auth.getUser(token);
  if(authError||!user?.user)return json({error:'unauthorized'},401);
  if(!aal2(token))return json({error:'mfa_required'},403);
  let body:any;try{body=await req.json()}catch{return json({error:'invalid_json'},400)}
  const academy=body.academyId, pdf=String(body.pdf||'');
  if(!uuid(academy))return json({error:'invalid_academy'},400);
  const pa=await admin.from('platform_admins').select('user_id').eq('user_id',user.user.id).maybeSingle();
  if(!pa.data){const m=await admin.from('academy_members').select('user_id').eq('user_id',user.user.id).eq('academy_id',academy).maybeSingle();if(!m.data)return json({error:'forbidden'},403);}
  if(!/^[A-Za-z0-9+/=]+$/.test(pdf)||!pdf.startsWith('JVBERi'))return json({error:'not_pdf'},400); // %PDF
  if(pdf.length>24_000_000)return json({error:'too_big'},413); // 약 18MB
  const subj=clean(body.subj,40), unit=clean(body.unit,40), grade=clean(body.grade,40)||'전체', note=clean(body.note,300), mode=body.mode==='trigger'?'trigger':'keep';
  if(!subj||/\//.test(subj+unit))return json({error:'invalid_unit'},400);
  // 하루 사용 횟수(학원별). 표가 없으면(sql/drill_pdf.sql 미실행) 세지 않고 넘어간다.
  const day=new Date(Date.now()+9*3600e3).toISOString().slice(0,10);
  const used=await admin.from('drill_ai_usage').select('n').eq('academy_id',academy).eq('day',day).maybeSingle();
  if(!used.error){ if((used.data?.n||0)>=DAILY)return json({error:'daily_limit',limit:DAILY},429);
   await admin.from('drill_ai_usage').upsert({academy_id:academy,day,n:(used.data?.n||0)+1},{onConflict:'academy_id,day'}); }

  const r=await fetch('https://api.anthropic.com/v1/messages',{method:'POST',headers:{'x-api-key':apiKey,'anthropic-version':'2023-06-01','content-type':'application/json'},
   body:JSON.stringify({model,max_tokens:32000,stream:true,
    system:'당신은 학원 문제집 PDF를 학습 앱의 드릴 문제로 옮기는 도우미입니다. 정해진 양식만 출력합니다. 정답이 틀리면 학생이 잘못 배우므로 정답은 반드시 다시 확인합니다.',
    messages:[{role:'user',content:[{type:'document',source:{type:'base64',media_type:'application/pdf',data:pdf}},{type:'text',text:prompt(mode,subj,unit,grade,note)}]}]})});
  if(!r.ok||!r.body){const t=await r.text().catch(()=>'');console.error('anthropic',r.status,t.slice(0,500));
   return json({error:r.status===413||/too long|too large|pages/i.test(t)?'pdf_too_long':'ai_failed'},502);}
  // Anthropic SSE → 글만 그대로 흘려보낸다. 끝에 '#__END__ <stop_reason>' 한 줄을 붙인다.
  const enc=new TextEncoder(), dec=new TextDecoder();
  const out=new ReadableStream({async start(ctrl){
   const rd=r.body!.getReader(); let buf='', stop='';
   try{ for(;;){ const {done,value}=await rd.read(); if(done)break; buf+=dec.decode(value,{stream:true});
     let i; while((i=buf.indexOf('\n'))>=0){ const line=buf.slice(0,i).trim(); buf=buf.slice(i+1); if(!line.startsWith('data:'))continue;
      let ev:any; try{ev=JSON.parse(line.slice(5))}catch{continue}
      if(ev.type==='content_block_delta'&&ev.delta?.type==='text_delta')ctrl.enqueue(enc.encode(ev.delta.text));
      else if(ev.type==='message_delta'&&ev.delta?.stop_reason)stop=ev.delta.stop_reason;
      else if(ev.type==='error'){stop='error';console.error('anthropic stream',JSON.stringify(ev).slice(0,500));} } }
   }catch(e){stop='error';console.error(e)}
   ctrl.enqueue(enc.encode(`\n#__END__ ${stop||'error'}\n`)); ctrl.close(); }});
  return new Response(out,{headers:{...cors,'Content-Type':'text/plain; charset=utf-8','Cache-Control':'no-store'}});
 }catch(e){console.error(e);return json({error:'server_error'},500)}
});
