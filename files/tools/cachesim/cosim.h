// Behavioral cache models with bus timing. See cachesim.py.
#include <algorithm>
#include <array>
#include <chrono>
#include <climits>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <functional>
#include <iterator>
#include <map>
#include <random>
#include <set>
#include <sstream>
#include <string>
#include <unordered_set>
#include <vector>
#include <thread>
#include <mutex>
#include <atomic>
using namespace std;
struct Ev{uint8_t k,j;uint16_t a,dt;uint8_t s,x;uint32_t v;};
struct Prog{string n;vector<Ev> e;double b[3][2];int suite=1;vector<uint8_t> img;}; static vector<Prog> PR;
struct G{int S=1,W=1,L=16,rep=0,sec=0,hash=0,ins=0;}; // rep 0 NRU 1 LRU 2 PLRU 3 FIFO 4 RAND; sec 0 line valid+dirty, 1 word valid, 2 word valid+dirty
struct Cfg{G i,d;bool uni=0,lit=0;int fi=0,fd=0,ipf=0,dpf=0,clean=0,wt=0,sb=0,evb=0,vic=0;int skew=0,pair=0,rnd=0,ldlat=0;int cost=0,noal=0,wpred=0,sbig=0,nrucl=0;int part=0,yield=0,ports=0,scan1=0,buf=64,stream=0;};
static int lg(int x){int r=0;while((1<<r)<x)r++;return r;}
static int repbits(const G&g){if(g.W==1)return 0;if(g.rep==0)return g.S*g.W;if(g.rep==1){double f=0;for(int i=2;i<=g.W;i++)f+=log2(i);return g.S*(int)ceil(f-1e-9);}if(g.rep==2)return g.S*(g.W-1);if(g.rep==5)return 2*g.S*g.W;if(g.rep==6)return 0;if(g.rep==3)return g.S*lg(g.W);return 0;}
static int cbits(const G&g,int ab,bool wb){int w=g.L/4,n0=((ab==16?0xC000:1<<ab)/g.L+g.S-1)/g.S,t=max(0,lg(n0));int u=g.sec==3?w/4:g.sec==4?w/2:w;int v=g.sec?u:1,d=!wb?0:(g.sec>=2?u:1);return g.S*g.W*(g.L*8+t+v+d)+repbits(g);}
static int bits(const Cfg&c){int b=c.buf;bool wb=!c.wt;if(c.uni)b+=cbits(c.i,16,wb);else b+=cbits(c.i,15,0)+cbits(c.d,c.lit?14:16,wb);
 int L=c.uni?c.i.L:c.d.L;b+=c.vic*(L*8+16-lg(L)+2);b+=c.sb*51;const G&eg=c.uni?c.i:c.d;if(c.evb)b+=L*8+16-lg(L)+1+(eg.sec==1||eg.sec==2?L/4:0);return b;}
static bool valid(const Cfg&c){auto ok=[](const G&g){return g.L>=4&&g.W>=1&&g.S>=1&&!(g.rep==2&&(g.W&(g.W-1)))&&!(g.sec&&g.L==4)&&!(g.sec==3&&g.L<32)&&!(g.sec==4&&g.L<16);};
 if(!ok(c.i)||(!c.uni&&!ok(c.d)))return 0;const G&d=c.uni?c.i:c.d;if((c.fi>=3)&&!c.i.sec)return 0;if(c.fd>=3&&!d.sec)return 0;if(c.wt&&(c.clean||c.evb||c.vic||d.sec==2))return 0;if(!c.wt&&c.sb)return 0;if(c.uni&&(c.lit||c.fi!=c.fd||c.ipf!=c.dpf||c.vic))return 0;if(c.part&&(!c.uni||c.part>=c.i.W))return 0;if(c.vic&&(d.sec))return 0;return bits(c)<=4500;}
struct Line{int ln=-1;uint32_t val=0,dir=0;uint8_t ref=0,rr=2;int nx=0;bool dirty=0;long stamp=0;long rdy[16];};
static inline int setof(const G&g,int ln){if(g.S&(g.S-1))return ln%g.S;if(g.hash&&g.S>1){int b=lg(g.S);return (ln^(ln>>b)^(ln>>(2*b)))&(g.S-1);}return ln&(g.S-1);}
struct Cache{G g;int skew=0;int cq=0,cost=0;vector<int> mru;vector<Line> v;vector<uint32_t> tr;vector<uint8_t> fp;long st=0;uint32_t rnd=0xACE1;
 void init(const G&x){g=x;v.assign(g.S*g.W,Line());mru.assign(g.S,-1);tr.assign(g.S,0);fp.assign(g.S,0);}
 int sk(int ln,int w){int b=lg(g.S);if(b==0)return 0;int h=ln>>b,x=ln;switch(w&3){case 0:break;case 1:x^=h;break;case 2:x^=h>>b;break;default:x^=h^(h>>(2*b));}x^=(w>>2)*(h>>1);return x&(g.S-1);}
 int find(int ln){if(skew){for(int w=0;w<g.W;w++){int i=sk(ln,w)*g.W+w;if(v[i].ln==ln)return i;}return -1;}int s=setof(g,ln)*g.W;for(int w=0;w<g.W;w++)if(v[s+w].ln==ln)return s+w;return -1;}
 void touch(int i,int nx=0,bool fresh=0,bool weak=0){Line&l=v[i];l.nx=nx;l.rr=fresh?(weak?3:2):0;if(fresh&&(weak||g.ins)){l.stamp=0;l.ref=0;return;}l.stamp=++st;int s=i/g.W,b=s*g.W,w=i-b;if(g.rep==2){int n=1;for(int k=lg(g.W)-1;k>=0;k--){int bit=(w>>k)&1;if(bit)tr[s]&=~(1u<<n);else tr[s]|=1u<<n;n=2*n+bit;}}
  l.ref=1;if(g.W>1&&!skew){bool all=1;for(int k=0;k<g.W;k++)if(!v[b+k].ref)all=0;if(all){for(int k=0;k<g.W;k++)v[b+k].ref=0;l.ref=1;}}}
 int victim(int ln){if(skew){int m=-1;for(int w=0;w<g.W;w++){int i=sk(ln,w)*g.W+w;if(v[i].ln<0)return i;}for(int w=0;w<g.W;w++){int i=sk(ln,w)*g.W+w;if(!v[i].ref)return i;if(m<0||v[i].stamp<v[m].stamp)m=i;}for(int w=0;w<g.W;w++){int i=sk(ln,w)*g.W+w;v[i].ref=0;}return m;}int s=setof(g,ln),b=s*g.W;
 if(cq){int L=g.L;bool code=ln*L<0x8000;int n=0,inv=-1;for(int w=0;w<g.W;w++){if(v[b+w].ln<0)inv=b+w;else if((v[b+w].ln*L<0x8000)==code)n++;}int q=code?cq:g.W-cq;
  auto pick=[&](bool own){int m=-1;for(int w=0;w<g.W;w++){Line&l=v[b+w];if(l.ln<0||((l.ln*L<0x8000)==code)!=own)continue;if(m<0||(!l.ref&&v[m].ref))m=b+w;}return m;};
  if(n>=q){int m=pick(1);if(m>=0)return m;}if(inv>=0)return inv;int m=pick(0);if(m>=0)return m;}for(int w=0;w<g.W;w++)if(v[b+w].ln<0)return b+w;if(cost&&g.rep==0){int m=-1,bs=-1;for(int w=0;w<g.W;w++){Line&l=v[b+w];if(l.ref)continue;int sc=(cost&1?!l.dirty*2:0)+(cost&2?(l.ln*g.L>=0x8000):0);if(sc>bs){bs=sc;m=b+w;}}if(m>=0)return m;}
 switch(g.rep){case 0:for(int w=0;w<g.W;w++)if(!v[b+w].ref)return b+w;return b;
  case 1:{int m=b;for(int w=1;w<g.W;w++)if(v[b+w].stamp<v[m].stamp)m=b+w;return m;}
  case 2:{int n=1;for(int k=0;k<lg(g.W);k++)n=2*n+((tr[s]>>n)&1);return b+n-g.W;}
  case 3:{int w=fp[s];fp[s]=(w+1)%g.W;return b+w;}
  case 5:{for(;;){for(int w=0;w<g.W;w++)if(v[b+w].rr>=3)return b+w;for(int w=0;w<g.W;w++)v[b+w].rr++;}}
  case 6:{int m=b;for(int w=1;w<g.W;w++)if(v[b+w].nx>v[m].nx)m=b+w;return m;}
  default:rnd=(rnd>>1)^((rnd&1)?0xB400u:0);return b+rnd%g.W;}}};
struct Sim{const Cfg&c;int p,ov;long now=0,bf=0,last=-9,nxt=-9,row=-1;bool lw=0;uint32_t rs=1;long np=0,nq=0,lastst=-9;Cache I,D;unordered_set<long> rb;const vector<int>*nxt_=0;int lastmiss=-9;long e_dt=0;int pfL=-1,pfln=-1;Cache*pfC=0;vector<Line> vb;vector<array<long,2>> sbq;long evfree=0;long ndirty=0;long im=0,dm=0;int scan=0;
 Sim(const Cfg&c,int p,int ov):c(c),p(p),ov(ov){I.init(c.i);if(c.uni)I.cq=c.part;I.cost=D.cost=c.cost;I.skew=D.skew=c.skew;if(!c.uni)D.init(c.d);}
 int beat(int x,bool w,bool seq){bool sr=x>=0x8000;int t;if(p==0)t=(seq&&(x>>4)==(last>>4))?0:(sr?13:21);else if(p==1){if(!sr)t=(seq&&(x>>5)==(last>>5))?0:6;else{if(row==(x>>10))t=seq?1:(w?2:6);else t=w?10:14;row=x>>10;}}
  else t=(lw==w&&x==nxt&&(x>>10)==(last>>10)&&(last>=0x8000)==sr)?(sr?15:23):(!sr?95:(w?36:48));last=x;nxt=x+4;lw=w;if(c.rnd){rs=rs*1103515245u+12345u;if((int)((rs>>16)%100)<c.rnd)t+=1+((rs>>20)&7);}return t+1;}
 // words of line in mask order starting at word f wrapping; records ready
 void readw(int base,int W,uint32_t need,int first,long*rdy){long t=bf;bool seq=0;int prev=-9;for(int n=0;n<W;n++){int w=(first+n)%W;if(!(need>>w&1)){seq=0;continue;}bool s=seq;t+=beat(base+4*w,0,s);rdy[w]=t;seq=1;prev=w;}bf=t;}
 void writew(int base,int W,uint32_t m){long t=bf;bool seq=0;for(int w=0;w<W;w++){if(!(m>>w&1)){seq=0;continue;}t+=beat(base+4*w,1,seq);if(c.ports)rb.insert(t);seq=1;}bf=t;}
 uint32_t wbmask(const G&g,const Line&l){uint32_t all=(g.L==128)?~0u:((1u<<(g.L/4))-1);if(g.sec==0)return all;if(g.sec==1)return l.val;if(g.sec>=3){int u=g.sec==3?4:2;uint32_t m=0;for(int w=0;w<g.L/4;w++)if(l.dir>>w&1)m|=(((1u<<u)-1)<<(w/u*u));return m&l.val;}return l.dir;}
 void clean(const G&g,Line&l){writew(l.ln*g.L,g.L/4,wbmask(g,l));l.dirty=0;l.dir=0;ndirty--;}
 void eager(long until){Cache&C=c.uni?I:D;const G&g=C.g;
  while(!sbq.empty()&&bf<until){writew(sbq[0][0],1,1);sbq.erase(sbq.begin());}
  if(!c.clean)return;while(ndirty>0&&bf<until){int f=-1,n=C.v.size();for(int k=0;k<n;k++){int i=(scan+k)%n;Line&l=C.v[i];if(!l.dirty||l.ln<0)continue;bool old=g.W==1?0:(g.rep==0?!l.ref:[&]{int b=i/g.W*g.W;for(int w=0;w<g.W;w++)if(C.v[b+w].stamp>l.stamp)return true;return false;}());if(c.clean==2||old){f=i;break;}}
   if(f<0)break;if(c.scan1){int d=(f-scan+n)%n+1;long st=max(bf,until-e_dt);if(st+d>until)break;bf=st+d;}scan=(f+1)%n;clean(g,C.v[f]);}}
 int alloc(Cache&C,int ln,bool isD){const G&g=C.g;int i=C.victim(ln);Line&l=C.v[i];
  if(l.ln>=0&&isD){if(c.vic){Line o=l;if(vb.size()>=(size_t)c.vic){if(vb[0].dirty){clean(g,vb[0]);}vb.erase(vb.begin());}vb.push_back(o);l.dirty=0;}
   else if(l.dirty){if(c.evb){if(evfree>now)now=evfree;pend=l;pendv=1;l.dirty=0;}else clean(g,l);}}
  l=Line();l.ln=ln;for(int w=0;w<16;w++)l.rdy[w]=0;return i;}
 Line pend;bool pendv=0;
 void flushpend(const G&g){if(pendv){if(bf<now)bf=now;writew(pend.ln*g.L,g.L/4,wbmask(g,pend));ndirty--;pendv=0;evfree=bf;}}
 void begin(int ln=-1){now+=ov;if(c.yield&&pfL>=0){Line&l=pfC->v[pfL];if(l.ln==pfln&&pfln!=ln&&bf>now){int W=pfC->g.L/4;uint32_t keep=0;long nb=LONG_MAX;for(int w=0;w<W;w++){if(l.rdy[w]<=now)keep|=1u<<w;else nb=min(nb,l.rdy[w]);}if(nb<bf){bf=nb;nxt=-9;if(pfC->g.sec)l.val=keep;else{l.ln=-1;l.val=0;}}}pfL=-1;}if(bf<now)bf=now;}
 // fetch what's missing for word w. returns when the core may go on
 void fill(Cache&C,int i,int w,int mode,bool wait){const G&g=C.g;Line&l=C.v[i];int W=g.L/4;uint32_t all=(W==32)?~0u:((1u<<W)-1),need=all&~l.val;int first=0;if(mode==2)first=w;if(g.sec>=3){int u=g.sec==3?4:2;need&=((1u<<u)-1)<<(w/u*u);}
  if(mode==3){need&=~((1u<<w)-1);}else if(mode==4)need=1u<<w;
  readw(l.ln*g.L,W,need,first,l.rdy);l.val|=need;if(wait)now=max(now,(mode==1||mode==2||mode==3)?l.rdy[w]:bf);}
 void prefetch(Cache&C,int ln,bool isD){const G&g=C.g;int a=ln*g.L;if(isD?(a>=0xC000):(a>=0x8000))return;if(C.find(ln)>=0)return;int i=alloc(C,ln,isD);Line&l=C.v[i];int W=g.L/4;uint32_t all=(1u<<W)-1;readw(a,W,all,0,l.rdy);l.val=all;pfL=i;pfC=&C;pfln=ln;if(isD)flushpend(g);}
 long run(const vector<Ev>&ev,int kwp,long lim){
  for(const Ev&e:ev){now+=e.dt;int nx=nxt_?(*nxt_)[&e-&ev[0]]:0;if(e.k==4&&e.j>kwp)continue;if(now>lim||bf>lim+20000)return LONG_MAX/4;
   e_dt=e.dt;if(c.clean||!sbq.empty())eager(now);
   bool f=e.k==0||e.k==4;bool toI=f||c.uni||(c.lit&&e.a<0x8000&&e.k==1);Cache&C=toI?I:D;const G&g=C.g;bool isD=c.uni||!toI;int ln=e.a/g.L,w=(e.a%g.L)/4;int mode=toI&&!(c.uni)?c.fi:c.fd;
   bool st=e.k==2||e.k==3;if(c.ports&&isD&&!rb.empty()){if(rb.count(now))now++;if(rb.size()>256)rb.clear();}int i=C.find(ln);
   if(e.k==4&&mode>0){if(i>=0&&(C.v[i].val>>w&1))continue;if(bf>now)continue;if(i<0)i=alloc(C,ln,isD);if(bf<now)bf=now;fill(C,i,w,mode,0);flushpend(g);C.touch(i);continue;}
   if(st&&c.wt){if(i>=0&&(C.v[i].val>>w&1))C.touch(i);int a=e.a&~3;if(c.sb==0){if(bf<now)bf=now;writew(a,1,1);now=bf;}else{bool co=0;for(auto&q:sbq)if(q[0]==a)co=1;if(!co){if((int)sbq.size()>=c.sb){if(bf<now)bf=now;writew(sbq[0][0],1,1);now=max(now,bf);sbq.erase(sbq.begin());}sbq.push_back({(long)a,0});}}continue;}
   if(i>=0){int ss=i/g.W;bool miss_=C.mru[ss]!=i;C.mru[ss]=i;if(e.k==0||!f){np++;if(miss_)nq++;}if(miss_&&((c.wpred&1&&!f)||(c.wpred&2&&e.k==0)))now++;}
   if(i>=0&&(C.v[i].val>>w&1)){Line&l=C.v[i];if(l.rdy[w]>now)now=l.rdy[w];C.touch(i,nx);if(st){if(!l.dirty){l.dirty=1;ndirty++;}l.dir|=1u<<w;}
    if(c.ipf==2&&f&&e.k==0&&!c.uni&&bf<=now)prefetchidle(C,ln+1,isD);continue;}
   (f?im:dm)++;
   if(i<0&&c.vic&&isD){bool got=0;for(size_t q=0;q<vb.size();q++)if(vb[q].ln==ln){Line v=vb[q];vb.erase(vb.begin()+q);int j=C.victim(ln);if(C.v[j].ln>=0)vb.push_back(C.v[j]);C.v[j]=v;now+=2;C.touch(j);if(st){if(!C.v[j].dirty){C.v[j].dirty=1;ndirty++;}}got=1;break;}if(got)continue;}
   if(i<0&&e.k==2&&c.noal){bool str=(e.a&~3)==lastst+4;lastst=e.a&~3;if(c.noal==1||str){if(bf<now)bf=now;writew(e.a&~3,1,1);now=c.sbig?now:bf;continue;}}
   if(e.k==2)lastst=e.a&~3;
   bool nofetch=e.k==2&&(g.sec==1||g.sec==2);
   if(!nofetch||i<0)if(!nofetch)begin(ln);
   if(!sbq.empty()&&!st){bool m=0;for(auto&q:sbq)if(q[0]/g.L==ln)m=1;if(m){while(!sbq.empty()){writew(sbq[0][0],1,1);sbq.erase(sbq.begin());}}}
   if(i<0){long n0=now;long b0=bf;if(nofetch&&bf<now)bf=now;i=alloc(C,ln,isD);if(nofetch&&bf>now&&!c.evb&&bf!=b0&&!(c.sbig&&st))now=max(now,bf);(void)n0;}
   if(nofetch){C.v[i].val|=1u<<w;C.v[i].rdy[w]=0;}else fill(C,i,w,mode,1);
   if(pendv){flushpend(g);}
   bool weak=c.stream&&!f&&ln==lastmiss+1;if(!f)lastmiss=ln;C.touch(i,nx,1,weak);Line&l=C.v[i];if(st){if(!l.dirty){l.dirty=1;ndirty++;}l.dir|=1u<<w;}
   if(!nofetch&&c.pair&&e.a<0x8000&&e.k<2)prefetch(C,ln^1,isD);
   if(!nofetch){if(f&&e.k==0&&c.ipf)prefetch(C,ln+1,isD);else if(!f&&c.dpf&&isD)prefetch(C,ln+1,isD);}
  }
  if(bf>now)now=bf;bf=now;while(!sbq.empty()){writew(sbq[0][0],1,1);sbq.erase(sbq.begin());}
  Cache&C=c.uni?I:D;for(auto&l:C.v)if(l.ln>=0&&l.dirty)clean(C.g,l);for(auto&l:vb)if(l.dirty)clean(C.g,l);now=max(now,bf);return now;}
 long finish(){if(bf>now)now=bf;bf=now;while(!sbq.empty()){writew(sbq[0][0],1,1);sbq.erase(sbq.begin());}
  Cache&C=c.uni?I:D;for(auto&l:C.v)if(l.ln>=0&&l.dirty)clean(C.g,l);for(auto&l:vb)if(l.dirty)clean(C.g,l);now=max(now,bf);return now;}
 void rune(const Ev&e0){vector<Ev> ev{e0};int kwp=9;long lim=LONG_MAX/8;(void)lim;for(const Ev&e:ev){now+=e.dt;int nx=0;if(e.k==4&&e.j>kwp)continue;
   e_dt=e.dt;if(c.clean||!sbq.empty())eager(now);
   bool f=e.k==0||e.k==4;bool toI=f||c.uni||(c.lit&&e.a<0x8000&&e.k==1);Cache&C=toI?I:D;const G&g=C.g;bool isD=c.uni||!toI;int ln=e.a/g.L,w=(e.a%g.L)/4;int mode=toI&&!(c.uni)?c.fi:c.fd;
   bool st=e.k==2||e.k==3;if(c.ports&&isD&&!rb.empty()){if(rb.count(now))now++;if(rb.size()>256)rb.clear();}int i=C.find(ln);
   if(e.k==4&&mode>0){if(i>=0&&(C.v[i].val>>w&1))continue;if(bf>now)continue;if(i<0)i=alloc(C,ln,isD);if(bf<now)bf=now;fill(C,i,w,mode,0);flushpend(g);C.touch(i);continue;}
   if(st&&c.wt){if(i>=0&&(C.v[i].val>>w&1))C.touch(i);int a=e.a&~3;if(c.sb==0){if(bf<now)bf=now;writew(a,1,1);now=bf;}else{bool co=0;for(auto&q:sbq)if(q[0]==a)co=1;if(!co){if((int)sbq.size()>=c.sb){if(bf<now)bf=now;writew(sbq[0][0],1,1);now=max(now,bf);sbq.erase(sbq.begin());}sbq.push_back({(long)a,0});}}continue;}
   if(i>=0){int ss=i/g.W;bool miss_=C.mru[ss]!=i;C.mru[ss]=i;if(e.k==0||!f){np++;if(miss_)nq++;}if(miss_&&((c.wpred&1&&!f)||(c.wpred&2&&e.k==0)))now++;}
   if(i>=0&&(C.v[i].val>>w&1)){Line&l=C.v[i];if(l.rdy[w]>now)now=l.rdy[w];C.touch(i,nx);if(st){if(!l.dirty){l.dirty=1;ndirty++;}l.dir|=1u<<w;}
    if(c.ipf==2&&f&&e.k==0&&!c.uni&&bf<=now)prefetchidle(C,ln+1,isD);continue;}
   (f?im:dm)++;
   if(i<0&&c.vic&&isD){bool got=0;for(size_t q=0;q<vb.size();q++)if(vb[q].ln==ln){Line v=vb[q];vb.erase(vb.begin()+q);int j=C.victim(ln);if(C.v[j].ln>=0)vb.push_back(C.v[j]);C.v[j]=v;now+=2;C.touch(j);if(st){if(!C.v[j].dirty){C.v[j].dirty=1;ndirty++;}}got=1;break;}if(got)continue;}
   if(i<0&&e.k==2&&c.noal){bool str=(e.a&~3)==lastst+4;lastst=e.a&~3;if(c.noal==1||str){if(bf<now)bf=now;writew(e.a&~3,1,1);now=c.sbig?now:bf;continue;}}
   if(e.k==2)lastst=e.a&~3;
   bool nofetch=e.k==2&&(g.sec==1||g.sec==2);
   if(!nofetch||i<0)if(!nofetch)begin(ln);
   if(!sbq.empty()&&!st){bool m=0;for(auto&q:sbq)if(q[0]/g.L==ln)m=1;if(m){while(!sbq.empty()){writew(sbq[0][0],1,1);sbq.erase(sbq.begin());}}}
   if(i<0){long n0=now;long b0=bf;if(nofetch&&bf<now)bf=now;i=alloc(C,ln,isD);if(nofetch&&bf>now&&!c.evb&&bf!=b0&&!(c.sbig&&st))now=max(now,bf);(void)n0;}
   if(nofetch){C.v[i].val|=1u<<w;C.v[i].rdy[w]=0;}else fill(C,i,w,mode,1);
   if(pendv){flushpend(g);}
   bool weak=c.stream&&!f&&ln==lastmiss+1;if(!f)lastmiss=ln;C.touch(i,nx,1,weak);Line&l=C.v[i];if(st){if(!l.dirty){l.dirty=1;ndirty++;}l.dir|=1u<<w;}
   if(!nofetch&&c.pair&&e.a<0x8000&&e.k<2)prefetch(C,ln^1,isD);
   if(!nofetch){if(f&&e.k==0&&c.ipf)prefetch(C,ln+1,isD);else if(!f&&c.dpf&&isD)prefetch(C,ln+1,isD);}
  }
}

 void prefetchidle(Cache&C,int ln,bool isD){if(bf<now)bf=now;prefetch(C,ln,isD);}
};
static void load(){ifstream m("meta2.txt");string l;while(getline(m,l)){stringstream ss(l);Prog P;ss>>P.n>>P.suite;for(int p=0;p<3;p++)for(int q=0;q<2;q++)ss>>P.b[p][q];ifstream f(P.n+".tr2",ios::binary);vector<char> b((istreambuf_iterator<char>(f)),{});P.img.assign(b.begin(),b.begin()+0xC000);static_assert(sizeof(Ev)==12);P.e.resize((b.size()-0xC000)/12);for(size_t i=0;i<P.e.size();i++){const uint8_t*q=(const uint8_t*)b.data()+0xC000+12*i;Ev&e=P.e[i];e.k=q[0];e.j=q[1];memcpy(&e.a,q+2,2);memcpy(&e.dt,q+4,2);e.s=q[6];memcpy(&e.v,q+8,4);}PR.push_back(P);}
 stable_sort(PR.begin(),PR.end(),[](const Prog&a,const Prog&b){auto k=[](const Prog&x){return !x.suite?9:x.n=="suite_tree"?0:x.n=="suite_memcopy_long"?1:x.n=="suite_matmult"?2:3;};return k(a)<k(b);});}
static map<string,double> PC={{"suite_objsort",.0266},{"suite_matmult",.0032},{"suite_tree",.0050}},BS={{"suite_memcopy",30146},{"suite_memcopy_long",56448},{"suite_objsort",63241},{"suite_matmult",116209},{"suite_interp",105090},{"suite_tree",72933}};
static vector<int> nextuse(const Cfg&c,const vector<Ev>&e,int k){vector<int> n(e.size(),INT_MAX);unordered_map<long,int> last;for(int i=(int)e.size()-1;i>=0;i--){if(e[i].k==4&&e[i].j>k)continue;bool f=e[i].k==0||e[i].k==4;bool I=f||c.uni||(c.lit&&e[i].a<0x8000&&e[i].k==1);long key=(long)I<<32|(e[i].a/(I?c.i.L:c.d.L));auto it=last.find(key);if(it!=last.end())n[i]=it->second;last[key]=i;}return n;}
static double T(const Cfg&c,const Prog&P,int p,int k,int ov=2){Sim s(c,p,ov);vector<int> nu;if(c.i.rep==6||c.d.rep==6){nu=nextuse(c,P.e,k);s.nxt_=&nu;}double t=s.run(P.e,k,LONG_MAX/8);if(c.uni&&P.suite){auto a=PC.find(P.n);if(a!=PC.end())t+=a->second*BS.at(P.n);}return t;}
static array<double,3> sc(const Cfg&c,int ov=2,double cut=99){array<double,3> r;for(int p=0;p<3;p++){double w=0;for(auto&P:PR)if(P.suite){for(int k:{2,4})w=max(w,T(c,P,p,k,ov)/P.b[p][1]);if(w>cut)break;}r[p]=w;}return r;}
