#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
// load <потоков> <МБ на поток> <секунд>
int main(int c,char**v){int n=atoi(v[1]);size_t m=(size_t)atoi(v[2])<<20;alarm(atoi(v[3]));for(int i=1;i<n;i++)if(!fork()){alarm(atoi(v[3]));break;}
unsigned char*p=malloc(m);unsigned s=getpid();for(size_t i=0;i<m;i+=8){s=s*1103515245+12345;*(unsigned long*)(p+i)=(unsigned long)s*s;}for(;;)for(size_t i=0;i<m;i+=4096)p[i]++;}
