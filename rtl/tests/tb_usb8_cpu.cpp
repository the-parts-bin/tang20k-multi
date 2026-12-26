// usb8_cpu against a model of its instructions: random programs, compared
// after each instruction (registers) and now and then (the RAM)
#include "Vtb_usb8_cpu.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
typedef uint8_t u8; typedef uint16_t u16;
u16 rom[2048]; u8 M[256],A; bool Z,C,sk; int pc; u16 st[16]; int sp; long cnt[128];
static u8 add(int x,int y,int ci){int r=x+y+ci;C=r>255;Z=!(r&255);return r;}
static u8 sub(int x,int y,int b){int r=x-y-b;C=r<0;Z=!(r&255);return r;}
static u8 un(int n,u8 x,bool&s){u8 r;switch(n){case 0:return add(x,0,C);case 1:return sub(x,0,C);case 2:r=add(x,1,0);s=!r;return r;case 3:r=sub(x,1,0);s=!r;return r;
 case 4:return add(x,1,0);case 5:return sub(x,1,0);case 6:return 0;case 8:r=~x;Z=!r;return r;case 9:r=-x;Z=!r;return r;
 case 10:C=x&1;return x>>1;case 11:C=x>>7;return x<<1;case 12:r=(x>>1)|(C<<7);C=x&1;return r;case 13:r=(x<<1)|C;C=x>>7;return r;case 14:return x<<4|x>>4;}abort();}
static u8 two(int n,u8 x,u8 y){u8 r;switch(n){case 0:return add(x,y,0);case 1:return sub(x,y,0);case 2:return add(x,y,C);case 3:return sub(x,y,C);
 case 4:r=x&y;break;case 5:r=x|y;break;case 6:r=x^y;break;default:r=y;}Z=!r;return r;}
void step(){u16 i=rom[pc];int op=i>>8,k=i&255;int n=(pc+1)&2047;if(sk){sk=false;pc=n;return;}cnt[op]++;bool s=false;
 if(op==0){if(k>=0x60&&k<0x6f){if(k==0x67)n=(pc+A)&2047;else A=un(k&15,A,s);}else if(k==0x72){sp=(sp+1)&15;st[sp]=C<<9|Z<<8|A;}else if(k==0x73){A=st[sp];Z=st[sp]>>8&1;C=st[sp]>>9&1;sp=(sp-1)&15;}else if(k==0x7a){n=st[sp]&2047;sp=(sp-1)&15;}}
 else if(op==1){if(k&128)A=0xa0^0x3c^(k&31);}
 else if(op==2){A=k;n=st[sp]&2047;sp=(sp-1)&15;}
 else if(op==7){u8 p=M[k&254];if(k&1)A=M[p];else M[p]=A;}
 else if(op==10)M[k]=M[k]<<4|M[k]>>4;
 else if(op>=0x10&&op<0x18){if(op==0x17)M[k]=A;else M[k]=two(op&7,M[k],A);}
 else if(op>=0x18&&op<0x20)A=two(op&7,A,M[k]);
 else if(op>=0x20&&op<0x30){int u=op&15;if(u==7){u8 t=A;A=M[k];M[k]=t;}else if(u>=14){sub(A,M[k],0);s=(A==M[k])^(u&1);}else M[k]=un(u,M[k],s);}
 else if(op>=0x50&&op<0x58){if(op==0x57)A=k;else if((op&6)==2){sub(A,k,0);s=(A==k)^(op&1);}else A=two(op&7,A,k);}
 else if(op>=0x40&&op<0x48){bool b=M[k&127]>>((i>>7)&7)&1;s=b==(i>>10&1);}
 else if(op>=0x30&&op<0x38){int ad=k&127,bi=(i>>7)&7;bool b=(ad&16)?((0xa0|(ad&31))^0x3c)>>bi&1:(bi&1?C:Z);s=b==(i>>10&1);}
 else if(op>=0x60){if(op>=0x70){sp=(sp+1)&15;st[sp]=(pc+1)&2047;}n=i&2047;}
 else abort();
 sk=s;pc=n;}
int R(int n){return rand()%n;}
u16 gen(){switch(R(16)){case 0:{static int u[]={0,1,2,3,4,5,7,8,9,10,11,12,13,14};return 0x60|u[R(14)];}
 case 1:{static int u[]={0x72,0x73,0x7a,0,0x72,0x72};return u[R(6)];}case 2:return 0x180|0x10|R(16);case 3:return R(4)?0x5700|R(256):0x200|R(256);case 4:return 0x700|R(256);case 5:return 0xa00|R(256);
 case 6:case 7:return 0x1000|R(8)<<8|R(256);case 8:case 9:return 0x1800|R(8)<<8|R(256);case 10:case 11:return 0x2000|R(16)<<8|R(256);
 case 12:return 0x5000|R(8)<<8|R(256);case 13:return 0x4000|R(2048);case 14:{int io=R(2);return 0x3000|R(2)<<10|(io?R(8)<<7|0x10|R(16):R(2)<<7);}default:return R(3)?0x5700|R(256):(R(2)?0x6000:0x7000)|R(2048);}}
int main(int c,char**v){auto*t=new Vtb_usb8_cpu;long tot=0;auto ck=[&]{t->clk=0;t->eval();t->clk=1;t->eval();};
 for(int sd=1;sd<=300;sd++){srand(sd);t->rst=1;for(int i=0;i<2048;i++){rom[i]=i<16?0x72:gen();t->pa=i;t->pd=rom[i];t->pw=1;t->rw=i<256;t->ra=i;t->rwd=0;if(i<256)t->rwd=M[i]=R(256);ck();}
  t->pw=t->rw=0;for(int i=0;i<3;i++)ck();A=t->a;Z=t->z;C=t->c;sk=false;pc=0;sp=0;
  /* the stack's own contents: fill both the same by pushes */
  t->rst=0;t->clk=0;t->eval();ck(); 
  static bool first=true;(void)first;
  /* read the DUT's stack through the first pops is impossible: start with 16 pushes in ROM instead */
  for(long n=0;n<20000;n++){step();int lim=0;for(;;){t->clk=0;t->eval();bool l=t->last;t->clk=1;t->eval();if(l)break;if(++lim>5){puts("hang");return 1;}}
   if(t->a!=A||t->z!=Z||t->c!=C||t->pc!=pc||t->sp!=sp){printf("seed %d step %ld: dut a %02x z%d c%d pc %03x sp %d; model a %02x z%d c%d pc %03x sp %d\n",sd,n,t->a,t->z,t->c,t->pc,t->sp,A,Z,C,pc,sp);return 1;}tot++;
   if(n%500==499){for(int i=0;i<256;i++){t->ra=i;t->eval();if(t->rd!=M[i]){printf("ram %02x\n",i);return 1;}}}}}
 int un=0;for(int o=0;o<128;o++)if(cnt[o])un++;printf("ok: %ld instructions, %d opcode groups\n",tot,un);}
