// 아페라 자료실: 로그인한 학생의 학년에 맞는 자료 목록과, 비공개 PDF를 여는 1시간짜리 임시 링크를 준다.
// 학생 확인은 입장할 때 받은 세션 토큰(drill_student_sessions)으로 한다.
import {createClient} from 'npm:@supabase/supabase-js@2.49.4';
const service=JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS')||'{}')['apera2']||Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const admin=createClient(Deno.env.get('SUPABASE_URL')!,service,{auth:{persistSession:false,autoRefreshToken:false}});
const cors={'Access-Control-Allow-Origin':'https://awnoqwe.github.io','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Vary':'Origin'};
const response=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers:{...cors,'Content-Type':'application/json','Cache-Control':'no-store'}});
const uuid=(x:unknown)=>typeof x==='string'&&/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(x);
const TTL=3600;

Deno.serve(async(req)=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:cors});
 if(req.method!=='POST')return response({error:'method_not_allowed'},405);
 try{
  let body;try{body=await req.json()}catch{return response({error:'invalid_json'},400)}
  if(!uuid(body?.token))return response({error:'session_expired'},401);
  const ses=await admin.from('drill_student_sessions').select('student_id').eq('token',body.token).gt('expires_at',new Date().toISOString()).maybeSingle();
  if(ses.error)throw ses.error;
  if(!ses.data)return response({error:'session_expired'},401);
  const stu=await admin.from('students').select('academy_id,grade,approved').eq('id',ses.data.student_id).maybeSingle();
  if(stu.error)throw stu.error;
  if(!stu.data?.approved)return response({error:'session_expired'},401);
  const list=await admin.from('materials').select('id,kind,title,memo,url,path,file_name,size,created').eq('academy_id',stu.data.academy_id).contains('grades',[stu.data.grade]).order('created',{ascending:false}).limit(500);
  if(list.error)throw list.error;
  const paths=list.data.filter(m=>m.kind==='file').map(m=>m.path as string),signed=new Map<string,string>();
  if(paths.length){const s=await admin.storage.from('materials').createSignedUrls(paths,TTL);if(s.error)throw s.error;for(const x of s.data)if(x.path&&x.signedUrl)signed.set(x.path,x.signedUrl)}
  return response({ttl:TTL,items:list.data.map(({path,...m})=>({...m,url:m.kind==='file'?signed.get(path)||null:m.url}))});
 }catch(e){console.error('drill-materials',(e as Error)?.message||e);return response({error:'server'},500)}
});
