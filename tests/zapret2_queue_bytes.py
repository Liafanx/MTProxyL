#!/usr/bin/env python3
# Проверка реальных conntrack-счётчиков и очереди; запуск через unshare -n.
import json,os,socket,struct,subprocess,sys,threading,time
from pathlib import Path
REPO=Path(__file__).resolve().parents[1]
PORT=14443
A='192.0.2.1'; B='192.0.2.2'
def checksum(data):
 if len(data)%2:data+=b'\0'
 s=sum(struct.unpack('!%dH'%(len(data)//2),data));s=(s>>16)+(s&65535);s+=(s>>16);return (~s)&65535
def packet(src,dst,sport,dport,seq,ack,payload=b'',opts=b''):
 sip=socket.inet_aton(src);dip=socket.inet_aton(dst)
 tcp=struct.pack('!HHIIBBHHH',sport,dport,seq&0xffffffff,ack&0xffffffff,(5+len(opts)//4)<<4,16,65535,0,0)+opts+payload
 c=checksum(sip+dip+struct.pack('!BBH',0,6,len(tcp))+tcp);tcp=tcp[:16]+struct.pack('!H',c)+tcp[18:]
 ip=struct.pack('!BBHHHBBH4s4s',69,0,20+len(tcp),123,0,64,6,0,sip,dip)
 ip=ip[:10]+struct.pack('!H',checksum(ip))+ip[12:];return ip+tcp
def run(*args,**kwargs):return subprocess.check_output(args,**kwargs).decode()
def queued():
 j=json.loads(run('nft','-j','list','table','ip','probe'))
 result={}
 for x in j['nftables']:
  r=x.get('rule',{});expr=r.get('expr',[])
  if not any('queue' in e for e in expr):continue
  kind='data' if '"key": "bytes"' in json.dumps(expr) else 'control'
  count=next(e['counter']['packets'] for e in expr if 'counter' in e)
  result[(r['chain'],kind)]=count
 return result

def counters():
 j=json.loads(run('nft','-j','list','counters','ip','probe'))
 return {x['counter']['name']:[x['counter']['packets'],x['counter']['bytes']] for x in j['nftables'] if 'counter' in x}
if len(sys.argv)>1 and sys.argv[1]=='client':
 s=socket.socket();s.connect((A,PORT));print(s.getsockname()[1],flush=True)
 raw=socket.socket(socket.AF_INET,socket.SOCK_RAW,socket.IPPROTO_RAW)
 for line in sys.stdin:
  x=json.loads(line)
  if x['op']=='acks':
   for _ in range(44):raw.sendto(packet(B,A,s.getsockname()[1],PORT,x['seq'],x['ack'],opts=bytes.fromhex(x['opts'])),(A,0))
  elif x['op']=='data':s.sendall(b'x'*1900)
  elif x['op']=='bulk':s.sendall(b'x'*20000)
  elif x['op']=='close':s.close()
  else:break
  print('ok',flush=True)
 sys.exit()
childns=subprocess.Popen(['unshare','-n','sleep','300'])
try:
 time.sleep(.2)
 run('ip','link','set','lo','up');run('ip','link','add','srv','type','veth','peer','name','cli')
 run('ip','link','set','cli','netns',str(childns.pid));run('ip','addr','add',A+'/24','dev','srv');run('ip','link','set','srv','up')
 def cli(*args,**kwargs):return run('nsenter','-t',str(childns.pid),'-n',*args,**kwargs)
 cli('ip','link','set','lo','up');cli('ip','addr','add',B+'/24','dev','cli');cli('ip','link','set','cli','up')
 cli('nft','-f','-',input=b'table ip client {\nchain pre {\ntype filter hook prerouting priority raw;\ntcp sport 14443 ip length > 500 drop\n}\n}\n')
 run('sysctl','-qw','net.netfilter.nf_conntrack_acct=1')
 names=['in40','in4k','in12k','allin','out40','marked_untracked','marked_tracked','latefin']
 rules='table ip probe {\n'+''.join('counter '+n+' {}\n' for n in names)+'''
chain rawout {type filter hook output priority -401; policy accept;
 meta mark & 0x40000000 != 0 notrack
}
chain pre {type filter hook prerouting priority mangle; policy accept;
 tcp dport 14443 ct direction original ct original packets 1-40 counter name in40
 tcp dport 14443 ct direction original ct original bytes 0-4096 counter name in4k
 tcp dport 14443 ct direction original ct original bytes 0-12288 counter name in12k
 tcp dport 14443 ct direction original counter name allin
 tcp dport 14443 tcp flags & (fin | rst) != 0 ct original packets > 40 counter name latefin
}
chain post {type filter hook postrouting priority srcnat + 1; policy accept;
 meta mark & 0x40000000 != 0 ct state untracked counter name marked_untracked
 meta mark & 0x40000000 != 0 ct direction reply counter name marked_tracked
 tcp sport 14443 ct direction reply ct reply packets 1-40 counter name out40
}
}'''
 run('nft','-f','-',input=rules.encode())
 with __import__('tempfile').TemporaryDirectory() as work:
  run('bash','-c', '''INSTALL_DIR="$2"; source "$1/lib/nft.sh"
_zapret2_v3_queue_rules probe pre 'meta mark and 0x40000000 == 0 tcp dport 14443 ' original "$(zapret2_v3_bytes_match original)" 200
_zapret2_v3_queue_rules probe post 'meta mark and 0x40000000 == 0 tcp sport 14443 ' reply "$(zapret2_v3_bytes_match reply)" 200
''','_',str(REPO),work)
 listener=socket.socket();listener.bind((A,PORT));listener.listen()
 received=[0]
 def server():
  conn,_=listener.accept()
  with conn:
   while data:=conn.recv(65536):received[0]+=len(data)
 threading.Thread(target=server,daemon=True).start()
 capture=socket.socket(socket.AF_PACKET,socket.SOCK_RAW,socket.htons(0x0800));capture.bind(('srv',0));capture.settimeout(3)
 c=subprocess.Popen(['nsenter','-t',str(childns.pid),'-n',sys.executable,__file__,'client'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
 sport=int(c.stdout.readline())
 seq=ack=opts=None
 for _ in range(10):
  p=capture.recv(65536);ipoff=14; ihl=(p[ipoff]&15)*4; t=ipoff+ihl
  if p[ipoff+9]!=6:continue
  sp,dp,sq,ak,off,flags=struct.unpack('!HHIIBB',p[t:t+14])
  if sp==sport and dp==PORT and flags==16:
   seq,ack,opts=sq,ak,p[t+20:t+(off>>4)*4].hex();break
 assert seq is not None,'No handshake ACK'
 time.sleep(.1);before=counters()
 raw=socket.socket(socket.AF_INET,socket.SOCK_RAW,socket.IPPROTO_RAW);raw.setsockopt(socket.SOL_SOCKET,socket.SO_MARK,0x60000000)
 for off in range(0,55296,1300):raw.sendto(packet(A,B,PORT,sport,ack+off,seq,b'f'*min(1300,55296-off)),(B,0))
 time.sleep(.1);after=counters()
 def send(x):c.stdin.write(json.dumps(x)+'\n');c.stdin.flush();assert c.stdout.readline().strip()=='ok'
 send({'op':'acks','seq':seq,'ack':ack,'opts':opts});time.sleep(.1);acks=counters();qacks=queued()
 send({'op':'data'});time.sleep(.2);data=counters();qdata=queued()
 send({'op':'data'});time.sleep(.1)
 # Исчерпываем бюджет, затем проверяем FIN за его пределами.
 c.stdin.write(json.dumps({'op':'bulk'})+'\n');c.stdin.flush();assert c.stdout.readline().strip()=='ok'
 time.sleep(.2);qbulk=queued()
 send({'op':'close'});time.sleep(.2);closed=counters();qclosed=queued();c.stdin.close();c.wait(timeout=3)
 assert after['marked_untracked'][0]==43 and after['marked_tracked'][0]==0
 assert after['out40']==before['out40'], 'Injected packets affected reply accounting'
 assert acks['in40'][0]==40 and acks['allin'][0]>40
 assert data['in4k']==acks['in4k'], '4KiB threshold not reached'
 assert data['in12k'][0]>acks['in12k'][0]
 assert closed['latefin'][0]>0
 assert qdata[('pre','data')]>qacks[('pre','data')]
 assert qbulk[('pre','data')]==qclosed[('pre','data')]
 assert qclosed[('pre','control')]>qbulk[('pre','control')]
 assert received[0]==23800
 print('OK conntrack: notrack, ACK budget, payload, FIN after budget')
finally:
 childns.terminate();childns.wait(timeout=3)
