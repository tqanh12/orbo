#define GL_SILENCE_DEPRECATION
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>
typedef struct{int id,error;unsigned long long reply;void*data;}Ev; typedef struct{int kind;void*data;}P;
extern void*mpv_create(void);extern int mpv_initialize(void*),mpv_set_option_string(void*,const char*,const char*),mpv_command(void*,const char**);extern Ev*mpv_wait_event(void*,double);extern const char*mpv_error_string(int);
extern int mpv_render_context_create(void**,void*,P*),mpv_render_context_render(void*,P*);extern unsigned long long mpv_render_context_update(void*);extern void mpv_render_context_set_update_callback(void*,void(*)(void*),void*),mpv_render_context_report_swap(void*);
static pthread_mutex_t M=PTHREAD_MUTEX_INITIALIZER;static pthread_cond_t C=PTHREAD_COND_INITIALIZER;static int fresh,frames;static CGLContextObj gl;static void*rc;static double now(void){struct timeval t;gettimeofday(&t,0);return t.tv_sec+t.tv_usec/1e6;}
static void wake(void*x){pthread_mutex_lock(&M);fresh=1;pthread_cond_signal(&C);pthread_mutex_unlock(&M);}
static void*addr(void*c,const char*n){return dlsym(RTLD_DEFAULT,n);}
static void*drawer(void*x){CGLSetCurrentContext(gl);GLuint f,t;glGenFramebuffers(1,&f);glGenTextures(1,&t);glBindTexture(GL_TEXTURE_2D,t);glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA8,1280,720,0,GL_RGBA,GL_UNSIGNED_BYTE,0);glBindFramebuffer(GL_FRAMEBUFFER,f);glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,t,0);
 for(;;){pthread_mutex_lock(&M);while(!fresh)pthread_cond_wait(&C,&M);fresh=0;pthread_mutex_unlock(&M);unsigned long long u=mpv_render_context_update(rc);struct{int a,b,c,d;}fb={f,1280,720,0};int one=1,zero=0;P p[]={{3,&fb},{4,&one},{12,&zero},{0,0}};mpv_render_context_render(rc,p);glFlush();mpv_render_context_report_swap(rc);if(u&1)frames++;}}
int main(int n,char**v){void*c=mpv_create();if(!c){puts("no create");return 1;}
 const char*o[][2]={{"config","no"},{"load-scripts","no"},{"ytdl","no"},{"idle","yes"},{"keep-open","yes"},{"force-window","no"},{"hwdec","auto-safe"},{"vo","libmpv"},{"network-timeout","20"},{"sid","no"},{"cache","yes"},{"cache-pause-initial","no"},{"cache-pause-wait","4"},{"cache-secs","300"},{"demuxer-readahead-secs","300"},{"demuxer-seekable-cache","yes"},{"demuxer-max-bytes","256MiB"},{"demuxer-max-back-bytes","32MiB"},{"stream-buffer-size","4MiB"},{"stream-lavf-o","reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=8,multiple_requests=1"},{"background","color"},{"audio-client-name","Orbo"},{"terminal","yes"},{"msg-level","all=v"}};
 for(int i=0;i<sizeof o/sizeof*o;i++){int e=mpv_set_option_string(c,o[i][0],o[i][1]);if(e<0)printf("OPT %s %s\n",o[i][0],mpv_error_string(e));}
 for(int i=3;i<n;i++){char*k=strdup(v[i]),*q=strchr(k,'=');*q=0;mpv_set_option_string(c,k,q+1);}
 if(mpv_initialize(c)<0){puts("no init");return 1;}
 int a[]={99,0x3200,73,96,5,0},b[]={99,0x3200,0};CGLPixelFormatObj pf=0;int np;if(CGLChoosePixelFormat((void*)a,&pf,&np)||!pf)CGLChoosePixelFormat((void*)b,&pf,&np);printf("gl %d\n",CGLCreateContext(pf,0,&gl));CGLSetCurrentContext(gl);printf("GL %s | %s\n",glGetString(GL_RENDERER),glGetString(GL_VERSION));
 struct{void*(*g)(void*,const char*);void*x;}in={addr,0};P p[]={{1,"opengl"},{2,&in},{0,0}};printf("render %d\n",mpv_render_context_create(&rc,c,p));CGLSetCurrentContext(0);pthread_t t;pthread_create(&t,0,drawer,0);mpv_render_context_set_update_callback(rc,wake,0);
 double s=now(),r=0;const char*got="NOTHING",*l[]={"loadfile",v[2],"replace",0};mpv_command(c,l);while(now()-s<25){Ev*e=mpv_wait_event(c,.3);if(e->id==7){got="ENDFILE";r=now()-s;break;}if(e->id==21&&!r){got="RESTART";r=now()-s;s=now()-22;}}
 printf("\nRESULT %s: %s after %.1fs, %d frames\n",v[1],got,r,frames);fflush(stdout);_exit(0);}
