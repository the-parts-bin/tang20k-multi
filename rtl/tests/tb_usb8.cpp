// tb_usb8 [pair [seed]]: the two-port USB host (rtl/usb8) against simulated devices that check what it sends:
// bit times, SYNC, EOP, CRCs, addresses, toggles, how fast it answers.
#include "Vusb8_core.h"
#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>
#include <deque>
typedef std::vector<int> V;
static long now=0; static int fails=0;
#define FAIL(...) do{ if(fails++<12){printf("  %.3f ms: ",now/48e3);printf(__VA_ARGS__);puts("");} }while(0)
static V hex(const char*s){V v;for(;*s;){while(*s==' ')s++;if(!*s)break;v.push_back(strtol(s,(char**)&s,16));}return v;}
static int crc16(const V&b,int from){int c=0xffff;for(size_t i=from;i<b.size();i++)for(int k=0;k<8;k++){int f=(c^(b[i]>>k))&1;c>>=1;if(f)c^=0xa001;}return ~c&0xffff;}
static int crc5(int d){int c=0x1f;for(int i=0;i<11;i++){int f=(c^(d>>i))&1;c>>=1;if(f)c^=0x14;}return c^0x1f;}
struct Dev{
 const char*name; bool fs; int mps,ep,rlen; V dev,cfg,rep; int nakevery=3; bool magic=false,lit=false;
 // state
 bool on=false; int addr=0,naddr=-1; bool configured=false,proto=false,gotmagic=false; V resp; size_t rpos=0; int tog=1,etog=0; bool stin=false; V setup; int pend=0; // pend: 1 EP0 2 EP
 std::deque<V> q; V cur; int nakc=0; int sof=0; long lastsof=0; long maxack=0; long se0=0; int resets=0; int tokpid=0,tokep=0; bool dead=false; bool corrupt=false; int acks=0,sent=0; long minsof=1e9,maxsof=0;
 // rx line
 int st=0,last=1,ones=0,len=0; long edge=0,start=0; std::vector<int> bits; long eop=0; int lvl=1;
 // tx line
 std::vector<int> tx; double tpos=0; bool sending=false; long txat=0,txend=0; double per=0; bool waitack=false;
 double skew=1.0; double phase=0;
 int P()const{return fs?4:32;}
 void busreset(){addr=0;naddr=-1;configured=false;proto=false;gotmagic=false;resets++;lit=false;stin=false;pend=0;etog=0;waitack=false;sending=false;}
 void send(V b,long delay=-1){if(dead)return;tx.clear();int l=1,o=0;auto put=[&](int bit){if(!bit){l=!l;o=0;}else o++;tx.push_back(l);if(o==6){l=!l;o=0;tx.push_back(l);}};
  for(int k=0;k<7;k++)put(0);put(1);for(int x:b)for(int k=0;k<8;k++)put(x>>k&1);tx.push_back(2);tx.push_back(2);tx.push_back(1);
  txat=now+(delay<0?2*P()+rand()%(5*P()):delay);phase=(rand()%1000)/1000.0;wskew=(rand()%2001-1000)/1000.0*(fs?0.3:4.8);sending=true;}
 void data(int pid,V d){V b{pid};b.insert(b.end(),d.begin(),d.end());int c=crc16(b,1);b.push_back(c&255);b.push_back(c>>8);if(corrupt){b[1]^=4;corrupt=false;}else{waitack=true;if(!dead)sent++;}send(b);}
 void ctl(){V&s=setup;int L=s[6]|s[7]<<8;resp.clear();rpos=0;stin=false;tog=1;bool ok=true;
  if(s[0]==0x80&&s[1]==6){V d=s[3]==1?dev:s[3]==2?cfg:V();if(d.empty())ok=false;resp=d;}
  else if(s[0]==0x81&&s[1]==6&&s[3]==0x22){resp=rep;}
  else if(s[0]==0&&s[1]==5)naddr=s[2];
  else if(s[0]==0&&s[1]==9){if(s[2]!=cfg[5])FAIL("%s: configuration %d",name,s[2]);configured=true;}
  else if(s[0]==0x21&&s[1]==10)ok=false; // SET_IDLE: a stall is common
  else if(s[0]==0x21&&s[1]==11)proto=s[2]==0;
  else if(s[0]==0xc1&&s[1]==1&&L==20){gotmagic=true;resp=V(20,0x11);}
  else {FAIL("%s: unknown request %02x %02x",name,s[0],s[1]);ok=false;}
  if((int)resp.size()>L)resp.resize(L);stin=(s[0]&0x80)&&L;if(!ok)tog=-1;}
 void packet(const V&b){ // whole packet after SYNC
  if(b.empty())return;int pid=b[0];if((pid&15)!=(~pid>>4&15)){FAIL("%s: PID %02x",name,pid);return;}
  if(waitack){waitack=false;if(pid==0xd2){long d=start-txend;if(d>maxack)maxack=d;acks++;if(d>16*P())FAIL("%s: ACK after %.1f bits",name,double(d)/P());if(pend==1){rpos+=cur.size();tog^=1;if(!stin&&naddr>=0){addr=naddr;naddr=-1;}}else{etog^=1;if(!q.empty())q.pop_front();}return;}}
  if(pid==0xa5){if(b.size()!=3||b[1]!=0||b[2]!=0x10)FAIL("%s: bad SOF",name);tick();return;}
  if(pid==0x69||pid==0x2d||pid==0xe1){if(b.size()!=3){FAIL("%s: token of %zu",name,b.size());return;}int d=b[1]|(b[2]&7)<<8;if(crc5(d)!=b[2]>>3)FAIL("%s: CRC5",name);
   tokpid=0;if((d&127)!=addr)return;tokpid=pid;tokep=d>>7;if(pid!=0x69)return;
   if(tokep==0){pend=1;if(tog<0){send({0x1e});return;}if(nakc++%nakevery==0){send({0x5a});return;}cur.clear();if(stin)for(size_t i=rpos;i<resp.size()&&(int)cur.size()<mps;i++)cur.push_back(resp[i]);data(tog?0x4b:0xc3,cur);}
   else if(tokep==ep&&configured){pend=2;if(q.empty()||(magic&&!gotmagic)){send({0x5a});return;}cur=q.front();data(etog?0x4b:0xc3,cur);}
   else FAIL("%s: IN for endpoint %d",name,tokep);return;}
  if(pid==0xc3||pid==0x4b){if(!tokpid)return;V c(b.begin(),b.end()-2);if(crc16(c,1)!=(b[b.size()-2]|b[b.size()-1]<<8))FAIL("%s: CRC16",name);
   if(tokpid==0x2d){if(pid!=0xc3||c.size()!=9)FAIL("%s: SETUP's data",name);setup.assign(c.begin()+1,c.end());ctl();send({0xd2});}
   else if(tokep){if(magic&&tokep==5&&configured&&pid==0xc3&&c.size()==4&&c[1]==1&&c[2]==3&&c[3]>=6&&c[3]<=7)lit=true;else FAIL("%s: OUT to endpoint %d",name,tokep);send({0xd2});}else{if(pid!=0x4b||c.size()!=1)FAIL("%s: status packet",name);send({0xd2});}tokpid=0;return;}
  if(pid==0xd2)return;FAIL("%s: PID %02x",name,pid);}
 void tick(){sof++;if(lastsof&&now-lastsof<48000*20){long d=now-lastsof;if(d<minsof)minsof=d;if(d>maxsof)maxsof=d;}lastsof=now;}
 // l: 0 K, 1 J, 2 SE0 as on the bus when the host drives
 void rx(int l,bool host){
  if(l==2){if(++se0==48000*5)busreset();}else se0=0;
  if(l==st_l)return;long d=now-edge;int p=P();int prev=st_l;st_l=l;edge=now;
  if(prev==2){ // SE0 ended
   if(d>=48000)return; if(!host&&l==1){}
   if(d<2*p-2||d>2*p+2)FAIL("%s: SE0 of %ld clocks",name,d);
   if(st==0&&!fs){tick();return;} // keep-alive
   st=0;V b;for(size_t i=8;i+8<=bits.size();i+=8){int x=0;for(int k=0;k<8;k++)x|=bits[i+k]<<k;b.push_back(x);}if(bits.size()%8)FAIL("%s: %zu bits",name,bits.size());
   int s=0;for(int k=0;k<8&&k<(int)bits.size();k++)s|=bits[k]<<k;if(s!=0x80)FAIL("%s: SYNC %02x",name,s);txend_=0;packet(b);return;}
  if(st==0){if(l==0){st=1;start=now;bits.clear();ones=0;}return;}
  int n=(d+p/2)/p;if(labs(d-(long)n*p)>0)FAIL("%s: a bit of %ld clocks",name,d);
  // n bits at level prev: the first is a change (0), the rest 1s
  for(int k=0;k<n;k++){int bit=k?1:0;if(ones==6){if(bit)FAIL("%s: stuffing",name);ones=0;continue;}bits.push_back(bit);ones=bit?ones+1:0;}
 }
 int st_l=1; long txend_=0;
 // D- changes a little before or after D+: full speed up to 6 ns, low speed 100
 double wskew=0; int level(double o){long i=(long)floor((now-txat+phase+o)/(P()*skew));if(i<0)return 1;return i>=(long)tx.size()?1:tx[i];}
 // drives: returns -1 or level
 int drive(){if(!sending||now<txat)return -1;double p=P()*skew;size_t i=(size_t)((now-txat)/p+phase/p);if(i>=tx.size()){sending=false;return -1;}if(tx[i]==2)txend=(long)(txat+(tx.size()-1)*p);return tx[i];}
};
static Vusb8_core*t;
static std::vector<std::pair<int,V>> got;
static int lastrep=0;
static void clk(Dev*d[2]){
 int dp=0,dm=0;static int hl[2]={1,1};
 for(int p=0;p<2;p++){int l=2;Dev*x=d[p];bool h=t->oe>>p&1;int hdp=t->o_dp>>p&1,hdm=t->o_dm>>p&1;
  if(x&&x->on){int dr=x->drive();if(dr>=0){l=dr;if(h)FAIL("%s: both drive the bus",x->name);x->st_l=1;}
   else if(h){l=!hdp&&!hdm?2:(hdp==x->fs)?1:0;x->rx(l,true);}else{l=1;x->rx(1,false);}
   int a=l==2?0:(l==1)==x->fs,b=l==2?0:!a;if(dr>=0){int m=x->level(x->wskew);b=m==2?0:!((m==1)==x->fs);}dp|=a<<p;dm|=b<<p;}
  else if(h){dp|=hdp<<p;dm|=hdm<<p;}}
 (void)hl;t->dp=dp;t->dm=dm;t->clk48=0;t->eval();t->clk48=1;t->eval();now++;
 if(t->report!=lastrep){lastrep=t->report;V r;for(int i=0;i<7;i++)r.push_back(t->rpt>>(8*i)&255);got.push_back({t->report_port,r});}
}
static void run(Dev*d[2],double ms){for(long n=ms*48000;n--;)clk(d);}
static std::string S(const V&v){std::string s;char b[8];for(int x:v){sprintf(b,"%02x ",x);s+=b;}return s;}
static void expect(Dev*d[2],int p,V in,V want){got.clear();d[p]->q.push_back(in);run(d,20);for(auto&g:got)if(g.first==p&&V(g.second.begin(),g.second.begin()+want.size())==want)return;
 FAIL("%s: %s should give %s, got %s(%zu reports)",d[p]->name,S(in).c_str(),S(want).c_str(),got.empty()?"":S(got.back().second).c_str(),got.size());}
static V cfg(V body,int val=1){V c{9,2,(int)body.size()+9,0,1,val,0,0x80,50};c.insert(c.end(),body.begin(),body.end());return c;}
static V ddesc(int mps){return V{18,1,0,2,0,0,0,mps,0x6d,4,0x34,0x12,0,1,1,2,0,1};}
static Dev kbd(bool fs){Dev d;d.name=fs?"full-speed keyboard":"low-speed keyboard";d.fs=fs;d.mps=fs?64:8;d.ep=fs?2:1;d.dev=ddesc(d.mps);d.cfg=cfg(hex(fs?"9 4 0 0 1 3 1 1 0 9 21 10 1 0 1 22 41 0 7 5 82 3 8 0 1 9 4 1 0 1 3 0 0 0 9 21 10 1 0 1 22 20 0 7 5 83 3 8 0 1":"9 4 0 0 1 3 1 1 0 9 21 10 1 0 1 22 41 0 7 5 81 3 8 0 a"),fs?3:1);return d;}
static Dev mouse(bool fs){Dev d;d.name=fs?"full-speed mouse":"low-speed mouse";d.fs=fs;d.mps=8;d.ep=1;d.dev=ddesc(8);d.cfg=cfg(hex("9 4 0 0 1 3 1 2 0 9 21 10 1 0 1 22 34 0 7 5 81 3 4 0 a"));return d;}
// An 8BitDo Ultimate 2C Wired's own device and configuration descriptors
static const char*PAD8="1201000200000008c82d0a3114010102030109026a0003010080fa0904000002ff5d01001121000101258414000000001305080000070584032000010705050320000109040100010301010009211101000122a600070582031000080904020002030000000921110100012221000705830340000107050603400001";
static Dev xbox(){Dev d;d.name="8BitDo Ultimate 2C";d.fs=true;d.mps=8;d.ep=4;d.magic=true;const char*b=PAD8;V a;for(const char*s=b;s[0]>='0'&&s[1];s+=2){char h[3]={s[0],s[1],0};a.push_back(strtol(h,0,16));}d.dev.assign(a.begin(),a.begin()+18);d.cfg.assign(a.begin()+18,a.begin()+18+106);return d;}
static Dev lspad(){Dev d;d.name="low-speed SNES-style pad";d.fs=false;d.mps=8;d.ep=1;d.dev=ddesc(8);d.cfg=cfg(hex("9 4 0 0 1 3 0 0 0 9 21 10 1 0 1 22 59 0 7 5 81 3 8 0 a"));
 d.rep=hex("5 1 9 4 a1 1 a1 2 75 8 95 5 15 0 26 ff 0 35 0 46 ff 0 9 30 9 31 9 32 9 32 9 35 81 2 75 4 95 1 25 7 46 3b 1 65 14 9 39 81 42 65 0 75 1 95 a 25 1 45 1 5 9 19 1 29 a 81 2 6 0 ff 75 1 95 a 25 1 45 1 9 1 81 2 c0 a1 2 75 8 95 4 46 ff 0 26 ff 0 9 2 91 2 c0 c0");return d;}
static Dev fspad(){Dev d;d.name="full-speed HID pad, 16-bit signed, report ID";d.fs=true;d.mps=64;d.ep=3;d.dev=ddesc(64);d.cfg=cfg(hex("9 4 0 0 2 3 0 0 0 9 21 10 1 0 1 22 40 0 7 5 3 3 40 0 4 7 5 83 3 40 0 4"));
 d.rep=hex("5 1 9 5 a1 1 85 3 5 9 19 1 29 10 15 0 25 1 95 10 75 1 81 2 5 1 9 39 15 1 25 8 95 1 75 4 81 42 95 1 75 4 81 3 5 1 9 30 9 31 9 33 9 34 16 0 80 26 ff 7f 75 10 95 4 81 2 85 4 9 30 9 31 75 8 95 2 81 2 c0");return d;}
int main(int c,char**v){
 setvbuf(stdout,0,_IOLBF,0);
 int only=c>1?atoi(v[1]):-1;srand(c>2?atoi(v[2]):1);
 struct T{int a,b;const char*n;}; auto mk=[](int k)->Dev{switch(k){case 0:return xbox();case 1:return kbd(true);case 2:return kbd(false);case 3:return mouse(false);case 4:return mouse(true);case 5:return lspad();default:return fspad();}};
 int pairs[][2]={{0,1},{2,3},{4,0},{5,6},{6,2},{0,0},{1,5}};int typ[]={3,1,1,2,2,3,3};
 for(int i=0;i<7;i++){if(only>=0&&only!=i)continue;t=new Vusb8_core;now=0;fails=0;got.clear();lastrep=0;
  Dev a=mk(pairs[i][0]),b=mk(pairs[i][1]);Dev*d[2]={&a,&b};a.skew=a.fs?1.0025:1.015;b.skew=b.fs?0.9975:0.985;
  t->rst=1;for(int k=0;k<10;k++)clk(d);t->rst=0;a.on=true;run(d,40);b.on=true;
  int want=typ[pairs[i][0]]|typ[pairs[i][1]]<<2;long lim=now+48000L*1500;while(now<lim&&t->typ!=want)clk(d);
  double tm=now/48e3;printf("%s + %s:\n",a.name,b.name);if(t->typ!=want)FAIL("types %x, not %x",t->typ,want);
  auto chk=[&](int p,int k){switch(k){
   case 0:{V r(20,0);r[1]=0x14;r[7]=0x01;V x=r;x[2]=0x01;x[3]=0x10;expect(d,p,x,{0x7f,0,0x7f,0x7f,0x7f,0x20,0});x=r;x[2]=0x18;x[3]=0xe0;x[7]=0x90;expect(d,p,x,{0xff,0x7f,0x7f,0x7f,0x7f,0xd0,0x20});x=r;x[2]=0x20;x[3]=2;x[9]=0x7f;x[7]=0x80;expect(d,p,x,{0,0,0x7f,0x7f,0x7f,0,0x12});x=r;x[9]=0x81;expect(d,p,x,{0x7f,0xff,0x7f,0x7f,0x7f,0,0});if(!d[p]->gotmagic)FAIL("no start-up request");if(!d[p]->lit)FAIL("light not set");break;}
   case 1:case 2:expect(d,p,hex("2 0 4 5 0 0 0 0"),hex("2 0 4 5 0 0 0"));expect(d,p,hex("0 0 0 0 0 0 0 0"),hex("0 0 0 0 0 0 0"));if(!d[p]->proto)FAIL("%s: not in boot protocol",d[p]->name);break;
   case 3:case 4:expect(d,p,hex("1 fe 3"),hex("1 fe 3 0"));expect(d,p,hex("0 5 80"),hex("0 5 80 0"));if(!d[p]->proto)FAIL("%s: not in boot protocol",d[p]->name);break;
   case 5:expect(d,p,hex("0 7f 7f 7f 7f 1f 0 0"),hex("0 7f 7f 7f 7f 10 0"));expect(d,p,hex("7f ff 7f 7f 7f 8f 31 0"),hex("7f ff 7f 7f 7f 80 31"));break;
   case 6:expect(d,p,hex("3 21 3 0 0 0 0 80 0 0 0 0"),hex("7f 0 7f 7f 7f 10 32"));expect(d,p,hex("3 f 0 4 0 0 0 0 0 0 0 0"),hex("ff ff 7f 7f 7f f0 0"));expect(d,p,hex("3 0 0 0 ff 7f 1 0 0 0 0 0"),hex("ff 7f 7f 7f 7f 0 0"));break;}};
  if(!fails){chk(0,pairs[i][0]);chk(1,pairs[i][1]);
   // a damaged packet is asked for again, not reported
   got.clear();{Dev*x=d[1];int k=x->acks;V r=pairs[i][1]==0?V(20,0):V(8,0);if(pairs[i][1]==0){r[1]=0x14;r[3]=0x10;}else r[0]=pairs[i][1]==6?3:1;x->corrupt=true;x->q.push_back(r);run(d,25);if(x->acks!=k+1)FAIL("damaged packet: %d ACKs",x->acks-k);}
   // unplugged and back
   a.on=false;run(d,20);if((t->typ&3)||!(t->typ>>2))FAIL("types %x after unplugging port 0",t->typ);a.q.clear();a.busreset();a.lastsof=0;a.on=true;chk(1,pairs[i][1]);run(d,400);if(t->typ!=want)FAIL("types %x after plugging in again",t->typ);else chk(0,pairs[i][0]);
   // stops answering, then does again
   b.dead=true;run(d,1500);b.dead=false;b.q.clear();run(d,900);if(t->typ!=want)FAIL("types %x after a silent device",t->typ);else chk(1,pairs[i][1]);}
  for(Dev*x:{&a,&b})printf("  %s: slowest ACK %.1f bits, frames %.3f-%.3f ms, %d resets, %d of %d packets lost\n",x->name,double(x->maxack)/x->P(),x->minsof/48e3,x->maxsof/48e3,x->resets,x->sent-x->acks,x->sent);
  printf("  both ready after %.0f ms: %s\n",tm,fails?"FAIL":"pass");if(fails)c=99;delete t;}
 return c==99;}
