#!/usr/bin/env python3
"""Isolated, memory-only API fixtures for the Mac UIKit preview. Never proxies production."""
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from urllib.parse import urlsplit,parse_qs
import base64,hashlib,json,struct,datetime,threading,os,time
LOCK=threading.RLock()
UPLOADS=[]
RESPONSES=[]
THREAD_READS=[]
SUBSCRIPTIONS=[]
STAMP='2026-12-25T12:00:00.000Z'
THREADS=[{'id':'preview-research','title':'让 Hermes 使用研究技能检查结果','cwd':'/mnt/HDD/Codex','profile':'api','status':'idle','createdAt':STAMP,'canRetry':True,'runtimeSettings':{'model':'GPT-6.3-Astra','effort':'high','sandbox':'workspace-write','approvalPolicy':'on-request'}},{'id':'preview-other','title':'文件预览与原生布局检查','cwd':'/mnt/HDD','profile':'api','status':'idle','createdAt':STAMP}]
ITEMS=[{'id':'u1','kind':'user','text':'请检查所有 figure、table 的 note，并预览研究文件。','turnId':'turn1','createdAt':STAMP},{'id':'r1','kind':'reasoning','text':'先核对目录与表注，再检查 PDF。','turnId':'turn1','createdAt':STAMP},{'id':'c1','kind':'command','title':'检查文件','command':'ls data/external','output':'sample.pdf  readme.md','turnId':'turn1','createdAt':STAMP},{'id':'a1','kind':'agent','status':'final_answer','text':'已完成检查。**主稿与补充材料**的编号一致。\n\n[主稿 PDF](/mnt/HDD/sample.pdf) · [文本文件](/mnt/HDD/readme.md)\n\n| 项目 | 状态 |\n| --- | --- |\n| Table S1 | 已检查 |\n| Figure 1 | 已检查 |\n\n公式：$E=mc^2$\n\n```mermaid\nflowchart LR\nA[数据] --> B[分析]\nB --> C[结果]\n```','turnId':'turn1','createdAt':STAMP},{'id':'u2','kind':'user','text':'保持目标暂停，先不要发起新的研究任务。','turnId':'turn2','createdAt':STAMP},{'id':'a2','kind':'agent','status':'final_answer','text':'已确认，目标当前为**暂停**。本轮未向 Hermes 派单，也未修改文件。','turnId':'turn2','createdAt':STAMP}]
if os.environ.get('NATIVE_PREVIEW_CACHE_HISTORY'):
 ITEMS[:0]=[{'id':'seed-'+str(i),'kind':'user','text':'较早的本地缓存测试 '+str(i),'createdAt':STAMP} for i in range(int(os.environ["NATIVE_PREVIEW_CACHE_HISTORY"]))]
if os.environ.get('NATIVE_PREVIEW_LONG_CACHE'):
 ITEMS[-1]['text'] += ('\n\n'+('缓存中的长段落，用来验证同步进行时仍然可以向上滚动。'*5))*14
GOAL={'supported':True,'canControl':True,'goal':{'threadId':'preview-research','objective':'持续在同一个已有的 Hermes 会话中完成研究。','status':'paused','tokenBudget':100000,'tokensUsed':12500,'timeUsedSeconds':450}}
QUEUE=[{'id':'q1','text':'核对第一个本地测试条目','model':'GPT-6.3-Astra'},{'id':'q2','text':'核对第二个本地测试条目','model':'GPT-6.3-Astra'}]
MODELS=[{'id':'astra','model':'GPT-6.3-Astra','displayName':'GPT-6.3-Astra','supportedReasoningEfforts':[{'reasoningEffort':'low'},{'reasoningEffort':'medium'},{'reasoningEffort':'high'}],'serviceTiers':[{'id':'default','name':'标准'},{'id':'fast','name':'快速'}]}]
def snapshot(identifier):return {'thread':next((t for t in THREADS if t['id']==identifier),THREADS[0]),'items':ITEMS,'pendingRequests':[],'goalState':GOAL,'plan':[{'text':'核对研究文件','completed':True}],'tokenUsage':{'input':8000,'output':1000,'total':9000,'modelContextWindow':128000,'last':{'total':6400,'input':5400,'output':1000}}}
def pdf():
 objects=[b'<< /Type /Catalog /Pages 2 0 R >>',b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 420] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',b'<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>']
 stream=b'BT /F1 18 Tf 30 350 Td (Native PDF Preview) Tj ET';objects.append(b'<< /Length '+str(len(stream)).encode()+b' >>\nstream\n'+stream+b'\nendstream');data=b'%PDF-1.4\n';offsets=[0]
 for i,obj in enumerate(objects,1):offsets.append(len(data));data+=str(i).encode()+b' 0 obj\n'+obj+b'\nendobj\n'
 start=len(data);data+=b'xref\n0 6\n0000000000 65535 f \n'+b''.join(f'{offset:010d} 00000 n \n'.encode() for offset in offsets[1:])+b'trailer\n<< /Root 1 0 R /Size 6 >>\nstartxref\n'+str(start).encode()+b'\n%%EOF\n';return data
class Handler(BaseHTTPRequestHandler):
 protocol_version='HTTP/1.1'
 def log_message(self,*args):pass
 def send_json(self,data,code=200):
  raw=json.dumps({'ok':code<300,'data':data},ensure_ascii=False).encode();self.send_response(code);self.send_header('Content-Type','application/json');self.send_header('Set-Cookie','preview_session=fixture; Path=/; Max-Age=3600; HttpOnly');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw)
 def body(self):
  count=min(int(self.headers.get('Content-Length','0')),1024*1024);return json.loads(self.rfile.read(count) or b'{}')
 def do_GET(self):
  u=urlsplit(self.path);q=parse_qs(u.query,keep_blank_values=True);path=u.path
  if path=='/ws':return self.websocket()
  if path in ['/api/auth/status','/api/auth/session']:return self.send_json({'authenticated':True})
  if path=='/api/threads':
   THREAD_READS.append('list')
   return self.send_json({'threads':[t for t in THREADS if q.get('search',[''])[0] in t['title']],'nextCursor':None})
  if path.startswith('/api/models'):return self.send_json(MODELS)
  if path=='/api/audit':return self.send_json({'uploads':UPLOADS,'responses':RESPONSES,'threadReads':THREAD_READS,'subscriptions':SUBSCRIPTIONS})
  if path=='/api/profiles':return self.send_json({'official':{'signedIn':False},'api':{'configured':True}})
  if path=='/api/runtime/status':return self.send_json({k:{'entries':[]} for k in ['mcp','skills','plugins','hooks','quotas']})
  if path=='/api/fs/list':
   directory=q.get('path',['/mnt/HDD'])[0];return self.send_json({'path':directory,'parent':None if directory=='/' else directory.rsplit('/',1)[0] or '/','entries':[{'name':name,'path':directory.rstrip('/')+'/'+name,'type':kind} for name,kind in [('data','directory'),('Codex','directory'),('sample.pdf','file'),('readme.md','file')]]})
  if path=='/api/fs/raw' and q.get('path',[''])[0].endswith('.png'):
   raw=base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFklEQVR4nGNwaDhAEmIY1TCqYfhqAACldYAQpGTU2QAAAABJRU5ErkJggg==');self.send_response(200);self.send_header('Content-Type','image/png');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw);return
  if path in ['/api/fs/raw','/api/fs/word-preview','/api/fs/presentation-preview']:
   file=q.get('path',[''])[0];is_pdf=file.endswith('.pdf') or path!='/api/fs/raw';raw=pdf() if is_pdf else '# 原生文本预览\n\n这是本机测试内容。\n\n![本地图片](sample.png)\n\n[PDF 文件](/mnt/HDD/sample.pdf)\n'.encode();self.send_response(200);self.send_header('Content-Type','application/pdf' if is_pdf else 'text/plain; charset=utf-8');self.send_header('Content-Length',str(len(raw)));self.end_headers();self.wfile.write(raw);return
  if path=='/api/threads/preview-research/process/audit-old':
   cursor=q.get('cursor',[None])[0]
   if q.get('direction')!=['older'] or cursor not in (None,'page+a/b='):
    return self.send_json(None,503)
   item={'id':'audit-earliest' if cursor else 'audit-newest','kind':'command','command':'pwd','turnId':'audit-old'}
   return self.send_json({'items':[item],'nextCursor':None if cursor else 'page+a/b='})
  if path.endswith('/goal'):return self.send_json(GOAL)
  if path.endswith('/queue'):return self.send_json(QUEUE)
  if path.startswith('/api/threads/'):
   THREAD_READS.append('detail')
   time.sleep(float(os.environ.get('NATIVE_PREVIEW_DETAIL_DELAY','0')))
   return self.send_json(dict(snapshot(path.split('/')[3]),fixtureTransport='http'))
  self.send_json(None,404)
 def do_POST(self):
  u=urlsplit(self.path);path=u.path
  if path=='/api/uploads':
   count=int(self.headers.get('Content-Length','0'))
   if count>1024*1024:return self.send_json(None,413)
   raw=self.rfile.read(count);q=parse_qs(u.query);name=q.get('name',['attachment'])[0];mime=q.get('mime',['application/octet-stream'])[0];item={'id':'fixture-upload-'+str(len(UPLOADS)),'name':name,'path':'/fixture/uploads/'+name,'mime':mime,'size':len(raw),'kind':'image' if mime.startswith('image/') else 'file'};UPLOADS.append(item);return self.send_json(item,201)
  body=self.body()
  if path=='/api/auth/login':
   if os.environ.get('NATIVE_PREVIEW_LOGIN_CHECK') and body.get('password')!='retro-preview-test':
    return self.send_json({'authenticated':False},401)
   return self.send_json({'authenticated':True})
  if path=='/api/threads':
   thread=dict(THREADS[0],id='preview-new',title='新线程',cwd=body.get('cwd','/mnt/HDD'));THREADS.append(thread);return self.send_json({'thread':thread})
  if path=='/api/models/custom':
   model=dict(body,isCustom=True,supportedReasoningEfforts=[],serviceTiers=[]);MODELS.append(model);return self.send_json(model)
  if path=='/api/commands':return self.send_json({'stdout':'本地预览：没有执行任何系统命令。','exitCode':0})
  if path.endswith('/fork') or path.endswith('/branch') or path.endswith('/continue'):return self.send_json({'thread':THREADS[1]})
  return self.send_json({})
 def do_PATCH(self):
  body=self.body();path=urlsplit(self.path).path
  if path.endswith('/queue'):
   action=body.get('action')
   if action=='delete':QUEUE[:]=[entry for entry in QUEUE if entry['id']!=body.get('id')]
   elif action=='edit':
    for entry in QUEUE:
     if entry['id']==body.get('id'):entry['text']=body.get('text','')
   elif action=='reorder':
    by_id={entry['id']:entry for entry in QUEUE};ids=body.get('ids',[])
    if len(ids)==len(QUEUE) and set(ids)==set(by_id):QUEUE[:]=[by_id[key] for key in ids]
   return self.send_json(QUEUE)
  if path.endswith('/goal'):
   if GOAL['goal'] is None:GOAL['goal']={'threadId':'preview-research','tokensUsed':0,'timeUsedSeconds':0,'status':'paused'}
   GOAL['goal'].update(body);return self.send_json(GOAL)
  self.send_json({})
 def do_DELETE(self):
  path=urlsplit(self.path).path
  if path.endswith('/goal'):GOAL['goal']=None;return self.send_json(GOAL)
  if path=='/api/models/custom':
   body=self.body();MODELS[:]=[m for m in MODELS if m.get('model')!=body.get('model')]
  self.send_json(None)
 def websocket(self):
  key=self.headers.get('Sec-WebSocket-Key','');accept=base64.b64encode(hashlib.sha1((key+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest()).decode();self.send_response(101);self.send_header('Upgrade','websocket');self.send_header('Connection','Upgrade');self.send_header('Sec-WebSocket-Accept',accept);self.end_headers()
  def send(obj,opcode=1):
   raw=json.dumps(obj,ensure_ascii=False).encode() if opcode==1 else obj;count=len(raw);header=bytes([0x80|opcode,count]) if count<126 else bytes([0x80|opcode,126])+struct.pack('!H',count) if count<65536 else bytes([0x80|opcode,127])+struct.pack('!Q',count);self.wfile.write(header+raw);self.wfile.flush()
  try:
   while True:
    header=self.rfile.read(2)
    if len(header)!=2:break
    opcode=header[0]&15;count=header[1]&127
    if count==126:count=struct.unpack('!H',self.rfile.read(2))[0]
    elif count==127:count=struct.unpack('!Q',self.rfile.read(8))[0]
    if count>1024*1024:break
    mask=self.rfile.read(4) if header[1]&128 else b'';raw=self.rfile.read(count)
    if mask:raw=bytes(value^mask[i%4] for i,value in enumerate(raw))
    if opcode==8:break
    if opcode==9:send(raw,10);continue
    if opcode!=1:continue
    message=json.loads(raw);kind=message.get('type');identifier=message.get('threadId','preview-research')
    if kind=='subscribe_thread':
     SUBSCRIPTIONS.append(identifier)
     time.sleep(float(os.environ.get('NATIVE_PREVIEW_SOCKET_DELAY','0')))
     send({'type':'thread_snapshot','snapshot':dict(snapshot(identifier),fixtureTransport='socket')})
    elif kind=='respond_request':RESPONSES.append(message)
    elif kind in ['start_turn','steer_turn','retry_last_turn','queue_turn']:
     ITEMS.extend([{'id':'u'+str(len(ITEMS)),'kind':'user','text':message.get('text',''),'turnId':'turn-test','createdAt':STAMP},{'id':'a'+str(len(ITEMS)),'kind':'agent','status':'final_answer','text':'本机预览已收到消息；没有创建服务器研究任务。','turnId':'turn-test','createdAt':STAMP}]);send({'type':'thread_snapshot','snapshot':snapshot(identifier)})
  except (OSError,ValueError,ConnectionError):pass
  self.close_connection=True
if __name__=='__main__':
 port=int(os.environ.get('NATIVE_PREVIEW_PORT','18889'));print(f'Native preview API: 127.0.0.1:{port}; isolated fixtures only',flush=True);ThreadingHTTPServer(('127.0.0.1',port),Handler).serve_forever()
