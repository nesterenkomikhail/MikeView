// MikeView. A read-only directory walk and cushion treemap renderer.
#ifdef __linux__
#define _GNU_SOURCE
#endif
#include "Core.h"
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <errno.h>
#include <fcntl.h>
#include <dirent.h>
#include <sys/stat.h>
#include <unistd.h>
#include <math.h>
#include <stdio.h>

const uint32_t shades[KINDS]={0xf44145,0xff8828,0xffcf1c,0x71c937,0x19b77c,
                              0x13bdda,0x2479fa,0x574de6,0xa64bea,0x999999};
static const char *extensions[KINDS]={
 "|mp4|mov|avi|mkv|webm|m4v|3gp|3g2|wmv|mpg|mpeg|mxf|mts|ts|m2ts|vob|flv|ogv|divx|asf|m2v|mpe|m1v|rmvb|mjpeg|h264|h265|hevc|dav|r3d|braw|dv|qt|",
 "|jpg|jpeg|jfif|jpe|pjpeg|png|gif|bmp|tif|tiff|psd|psb|heic|heif|avif|webp|svg|arw|raw|cr2|cr3|nef|nrw|dng|orf|raf|rw2|pef|srw|jxl|tga|ico|exr|jp2|eps|ai|cdr|indd|idml|afphoto|afdesign|xcf|icns|heifs|heics|pxm|procreate|",
 "|mp3|wav|wma|flac|aac|ogg|oga|opus|m4a|ape|aiff|aif|alac|aifc|amr|mid|midi|ac3|dts|m4b|mp2|m4p|dsf|dff|au|caf|wv|aifc|au|ac3|snd|",
 "|pdf|doc|docx|docm|dot|dotx|xls|xlsx|xlsb|xlsm|ppt|pptx|pptm|pps|ppsx|pot|txt|odt|ods|odp|rtf|csv|tsv|epub|fb2|djvu|md|mobi|azw|azw3|pages|numbers|keynote|one|xps|oxps|eml|msg|pst|ost|key|rtfd|textbundle|",
 "",
 "|zip|zipx|rar|7z|tar|gz|tgz|bz|bz2|xz|lz|lz4|zst|txz|cab|iso|vhd|vhdx|vmdk|vdi|img|dmg|bak|tib|tibx|wim|esd|sparseimage|sparsebundle|xip|cpio|ipa|",
 "|exe|com|msi|msix|msixbundle|msu|msp|appx|appxbundle|apk|jar|scr|cpl|run|deb|rpm|appimage|app|pkg|mpkg|command|xpc|appex|",
 "|dll|ocx|ax|lib|pyd|pdb|so|dylib|a|o|obj|class|pyc|node|mui|winmd|wasm|framework|bundle|dylib|kext|plugin|",
 "|c|h|cc|cpp|hpp|cxx|cs|fs|vb|rs|go|java|kt|swift|scala|pas|dpr|py|pyw|pl|rb|php|js|mjs|jsx|tsx|css|scss|html|htm|sql|asm|s|ps1|psm1|cmd|bat|vbs|sh|lua|r|sln|csproj|vcxproj|mm|m|swift|metal|xib|storyboard|xcconfig|",
 "|sys|tmp|temp|log|etl|evtx|evt|dmp|mdmp|hdmp|pf|blf|regtrans-ms|log1|log2|cache|chk|sdb|swap|swp|hiv|efi|cat|inf|plist|crash|ips|trace|asl|ds_store|vmem|strings|"};
static bool ends(const char *s, const char *tail){
    size_t n=strlen(s), k=strlen(tail);
    return n>=k&&!strcasecmp(s+n-k,tail);
}
int classify(const char *name){
#ifdef __linux__
    if (!strcasecmp(name,"swap.img") || !strcasecmp(name,"swap") ||
        !strncmp(name,"vmlinuz-",8) || !strncmp(name,"initrd.img-",11) ||
        ends(name,".journal") || ends(name,".journal~")) return SERVICE;
    if (ends(name,".snap") || ends(name,".flatpak")) return PROGRAM;
    const char *so=strstr(name,".so.");
    if (so && so[4] && strspn(so+4,"0123456789.")==strlen(so+4)) return COMPONENT;
#endif
    if (!strcasecmp(name,".DS_Store") || !strcasecmp(name,"sleepimage") ||
        !strcasecmp(name,"kernel") || !strncasecmp(name,"swapfile",8) ||
        !strncmp(name,"._",2)) return SERVICE;
    const char *dot=strrchr(name,'.');
    if (!dot || !dot[1] || strlen(dot)>25 || strchr(dot,'|')) return OTHER;
    char key[28]; snprintf(key,sizeof key,"|%s|",dot+1);
    for(char *p=key;*p;++p) if(*p>='A'&&*p<='Z') *p+='a'-'A';
    for(int k=0;k<KINDS;++k) if(strstr(extensions[k],key))return k;
    return OTHER;
}

static Node *newNode(Node *parent,const char *name,bool folder){
    Node *v=calloc(1,sizeof(Node)+strlen(name)+1);
    if(v){
        v->parent=parent;
        v->package=folder&&parent&&(ends(name,".app")||ends(name,".appex")||ends(name,".xpc"));
        v->kind=folder?-1:classify(name);
        strcpy(v->name,name);
    }
    return v;
}
char *nodePath(const Node *v){
    if(!v)return NULL;
    size_t size=1;
    for(const Node *p=v;p;p=p->parent) size+=strlen(p->name)+1;
    char *result=malloc(size);
    if(!result)return NULL;
    char *tail=result+size-1; *tail=0;
    for(const Node *p=v;p;p=p->parent){
        size_t n=strlen(p->name);
        tail-=n;memcpy(tail,p->name,n);
        if(p->parent&&strcmp(p->parent->name,"/")) *--tail='/';
    }
    memmove(result,tail,(size_t)(result+size-tail));
    return result;
}
static void releaseNode(Node *v){
    if(!v)return;
    for(unsigned i=0;i<v->n;++i)releaseNode(v->child[i]);
    free(v->child);free(v);
}
void freeScan(Scan *s){
    releaseNode(s->root);
    for(size_t i=0;i<s->skipped;i++)free(s->skips[i].path);
    free(s->skips);
    *s=(Scan){0};
}
static int reasonFor(int err){
    switch(err){
        case EPERM:case EACCES:return DENIED;
        case EBUSY:case EAGAIN:return BUSY;
        case ENOENT:case ENOTDIR:return MISSING;
        case ENAMETOOLONG:return LONGPATH;
        case ELOOP:return SYMBOLIC;
        default:return READERROR;
    }
}
static void skip(Scan *s,const char *path,int reason,int err){
    if(s->skipped==s->skipCapacity){
        size_t cap=s->skipCapacity?s->skipCapacity*2:64;
        Skip *v=realloc(s->skips,cap*sizeof(Skip));
        if(!v){s->failed=ENOMEM;return;}
        s->skips=v;s->skipCapacity=cap;
    }
    char *copy=strdup(path);
    if(!copy){s->failed=ENOMEM;return;}
    s->skips[s->skipped++]=(Skip){copy,reason,err};
    ++s->counts[reason];
}
static int bySize(const void *a,const void *b){
    const Node *x=*(Node *const *)a,*y=*(Node *const *)b;
    return x->bytes==y->bytes?strcmp(x->name,y->name):x->bytes>y->bytes?-1:1;
}
static bool allowedDevice(Scan *s,const struct stat *st){
    return (uint64_t)st->st_dev==s->device||(uint64_t)st->st_dev==s->dataDevice;
}
// Open each child relative to its parent, with no symlink traversal even on a rename.
static void walk(Scan *s,Node *v,DIR *dir,const char *path,unsigned depth){
    const int fd=dirfd(dir);
#if defined(__linux__) && defined(STATX_MNT_ID)
    // Device numbers alone do not catch bind mounts of this same filesystem.
    struct statx here;
    bool checkMount=!statx(fd,"",AT_EMPTY_PATH,STATX_MNT_ID,&here)
                    && (here.stx_mask & STATX_MNT_ID);
#endif
    const size_t base=strlen(path);
    size_t pathCap=base+300;char *full=malloc(pathCap);
    unsigned cap=0;
    if(!full)s->failed=ENOMEM;
    while(!s->failed&&!s->cancelled){
        errno=0;
        struct dirent *entry=readdir(dir);
        if(!entry){
            int err=errno;
            if(err)skip(s,path,reasonFor(err),err);
            break;
        }
        const char *name=entry->d_name;
        if(!strcmp(name,".")||!strcmp(name,".."))continue;
        size_t length=base+strlen(name)+2;
        if(length>pathCap){
            char *p=realloc(full,length);
            if(!p){s->failed=ENOMEM;break;}
            full=p;pathCap=length;
        }
        snprintf(full,pathCap,"%s%s%s",path,base==1&&*path=='/'?"":"/",name);
        struct stat st;
        if(fstatat(fd,name,&st,AT_SYMLINK_NOFOLLOW)<0){
            int err=errno;skip(s,full,reasonFor(err),err);continue;
        }
        if(S_ISLNK(st.st_mode)){skip(s,full,SYMBOLIC,0);continue;}
        if(!S_ISREG(st.st_mode)&&!S_ISDIR(st.st_mode)){skip(s,full,SPECIAL,0);continue;}
#ifdef __APPLE__
        if(s->startup&&!strcmp(full,"/System/Volumes/Data")){
            skip(s,full,MIRROR,0);continue;
        }
#ifdef SF_DATALESS
        if(st.st_flags & SF_DATALESS){skip(s,full,CLOUD,0);continue;}
#endif
#endif
        if(!allowedDevice(s,&st)){skip(s,full,VOLUME,0);continue;}
        bool folder=S_ISDIR(st.st_mode);
        if(folder&&depth>=256){skip(s,full,DEEP,0);continue;}
        if(v->n==cap){
            unsigned next=cap?cap*2:4;
            if(next<=cap){s->failed=ENOMEM;break;}
            Node **list=realloc(v->child,sizeof(Node*)*next);
            if(!list){s->failed=ENOMEM;break;}
            v->child=list;cap=next;
        }
        DIR *nested=NULL;
        if(folder){
            int sub=openat(fd,name,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
            if(sub<0){int err=errno;skip(s,full,reasonFor(err),err);continue;}
            struct stat actual;
            if(fstat(sub,&actual)||actual.st_dev!=st.st_dev||actual.st_ino!=st.st_ino){
                close(sub);skip(s,full,MISSING,ESTALE);continue;
            }
#if defined(__linux__) && defined(STATX_MNT_ID)
            struct statx child;
            if(checkMount && !statx(sub,"",AT_EMPTY_PATH,STATX_MNT_ID,&child)
               && (child.stx_mask & STATX_MNT_ID) && here.stx_mnt_id!=child.stx_mnt_id){
                close(sub);skip(s,full,VOLUME,0);continue;
            }
#endif
            nested=fdopendir(sub);
            if(!nested){int err=errno;close(sub);skip(s,full,reasonFor(err),err);continue;}
        }
        Node *c=newNode(v,name,folder);
        if(!c){if(nested)closedir(nested);s->failed=ENOMEM;break;}
        v->child[v->n++]=c;
        if(folder){
            ++s->folders;walk(s,c,nested,full,depth+1);
        }else{
            c->bytes=st.st_size>0?(uint64_t)st.st_size:0;
            if(c->kind==OTHER && (st.st_mode&0111))c->kind=PROGRAM;
            ++s->files;s->bytes+=c->bytes;
        }
        v->bytes+=c->bytes;
    }
    closedir(dir);free(full);
    if(!s->failed&&!s->cancelled&&v->n>1)qsort(v->child,v->n,sizeof(Node*),bySize);
}
void scanTree(Scan *s,const char *path){
    if(!path||*path!='/'){s->failed=EINVAL;return;}
    int fd=open(path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if(fd<0){s->failed=errno;skip(s,path,reasonFor(s->failed),s->failed);return;}
    struct stat st;
    if(fstat(fd,&st)<0){s->failed=errno;close(fd);return;}
    s->device=s->dataDevice=(uint64_t)st.st_dev;
    s->startup=!strcmp(path,"/");
#ifdef __APPLE__
    // APFS presents the system and data volumes as one startup disk using firmlinks.
    if(s->startup&&!stat("/Users",&st))s->dataDevice=(uint64_t)st.st_dev;
#endif
    DIR *dir=fdopendir(fd);
    if(!dir){s->failed=errno;close(fd);return;}
    s->root=newNode(NULL,path,true);
    if(!s->root){closedir(dir);s->failed=ENOMEM;return;}
    s->folders=1;
    walk(s,s->root,dir,path,0);
}

// Squarified Treemaps (Bruls, Huizing and van Wijk) with cushion shading.
typedef uint32_t U;
typedef struct { double a,b,c,d; } Surface;
static double larger(double x,double y){return x>y?x:y;}
static int big(int x,int y){return x>y?x:y;}
static int small(int x,int y){return x<y?x:y;}
static U clamp(double x){return x>255?255:(x<0?0:(U)x);}
static bool appendTile(Tile **tiles,size_t *count,size_t *capacity,Node *v,Box b){
    if(*count==*capacity){
        size_t next=*capacity?2*(*capacity):256;
        Tile *p=realloc(*tiles,next*sizeof(Tile));
        if(!p)return false;
        *tiles=p;*capacity=next;
    }
    (*tiles)[(*count)++]=(Tile){v,b};
    return true;
}
static void shade(Map *m,Node *v,Box b,Surface s){
 if(!appendTile(&m->tiles,&m->used,&m->capacity,v,b)){m->failed=true;return;}
 int filter=m->filter,relief=m->relief;
 bool colors=m->colors;
 int kind=v->package?PROGRAM:v->kind;
 U col=colors?shades[kind]:0x999999;
 double r=col>>16,g=(col>>8)&255,blue=col&255;
 U hash=(U)v->bytes*2654435761u;
 double lum=(.79+.21*(hash>>24)/255.0)*(filter<0||filter==kind?1.0:.18);
 double edge=small(b.w,b.h)>5?.66:.9;
 for(int y=b.y;y<b.y+b.h;y++){
  double ny=s.c*(y+.5)+s.d,ns=ny*ny+1,ly=1.04-ny*.34;
  U *at=m->pixels+(size_t)y*m->w+b.x;
  {
   U *indices=m->index+(size_t)y*m->w+b.x;
   for(int i=0;i<b.w;i++)indices[i]=(U)m->used;
  }
  for(int x=b.x;x<b.x+b.w;x++){
   double nx=s.a*(x+.5)+s.b;
   double en=relief?larger(0,(ly-.32*nx)/__builtin_sqrt(ns+nx*nx)):0;
   double light=(relief?.185+.84*en:.81)*lum*((x==b.x||y==b.y)?edge:1);
   double gleam=larger(0,en-.87)*94*lum;
   *at++=0xff000000u|(clamp(r*light+gleam)<<16)|(clamp(g*light+gleam)<<8)|clamp(blue*light+gleam);
  }
 }
}
static void layout(Map *m,Node *g,Box bounds,int depth,Surface parent){
 if(!g->bytes||!g->n||m->failed)return;
 int relief=m->relief;
 double x=bounds.x,y=bounds.y,w=bounds.w,h=bounds.h;
 double scale=w*h/g->bytes;
 U i=0,n=g->n;while(n&&g->child[n-1]->bytes==0)n--;
 while(i<n&&w>0.00001&&h>0.00001&&!m->failed){
  int hor=w>=h;
  double edge=hor?h:w,z=edge*edge,ratio=1e100,total=0;
  U j=i;
  for(;j<n;j++){
   double nxt=total+scale*g->child[j]->bytes,q=nxt*nxt;
   double test=larger(z*scale*g->child[i]->bytes/q,q/(z*scale*g->child[j]->bytes));
   if(test>ratio&&j>i)break;
   ratio=test;total=nxt;
  }
  double band=j==n?(hor?w:h):total/edge,pos=0;
  for(;i<j;i++){
   Node *v=g->child[i];
   double span=i+1==j?edge-pos:scale*v->bytes/band;
   double u=hor?x:x+pos,r=hor?y+pos:y;pos+=span;
   int xx=big(bounds.x,(int)(u+.5)),yy=big(bounds.y,(int)(r+.5));
   int ww=small(bounds.x+bounds.w,(int)(u+(hor?band:span)+.5))-xx;
   int hh=small(bounds.y+bounds.h,(int)(r+(hor?span:band)+.5))-yy;
   if(ww<=0||hh<=0)continue;
   if(m->failed)return;
   int gap=v->kind<0&&!v->package?(depth?1:2):0;
   if(ww>4*gap&&hh>4*gap){xx+=gap;yy+=gap;ww-=2*gap;hh-=2*gap;}
   Box b={xx,yy,ww,hh};
   double f=(relief==0?0:relief==1?.55:relief==2?1:1.55)*(v->kind>=0||v->package?1.24:(depth<2?.45:.15));
   Surface s={parent.a+2*f/ww,parent.b-f*(1+2.0*xx/ww),parent.c+2*f/hh,parent.d-f*(1+2.0*yy/hh)};
   if(v->kind>=0||v->package)shade(m,v,b,s);
   else{
    if(!depth&&ww>73&&hh>41&&!appendTile(&m->areas,&m->areaCount,&m->areaCapacity,v,b)){m->failed=true;return;}
    layout(m,v,b,depth+1,s);
   }
  }
  if(hor){x+=band;w-=band;}else{y+=band;h-=band;}
 }
}
void freeMap(Map *m){
    free(m->pixels);free(m->index);free(m->tiles);free(m->areas);
    *m=(Map){0};
}
bool renderMap(Map *m,Node *root,int w,int h,int relief,int filter,bool colors){
    freeMap(m);
    if(!root||w<=0||h<=0||(size_t)w*h>20000000)return false;
    m->w=w;m->h=h;m->filter=filter;m->relief=relief;m->colors=colors;
    m->pixels=malloc((size_t)w*h*sizeof(U));m->index=calloc((size_t)w*h,sizeof(U));
    if(!m->pixels||!m->index){freeMap(m);return false;}
    for(int i=0;i<w*h;i++)m->pixels[i]=0xff091426;
    layout(m,root,(Box){0,0,w,h},0,(Surface){0});
    if(m->failed){freeMap(m);return false;}
    return true;
}
Tile *tileAt(Map *m,int x,int y){
    if(x<0||y<0||x>=m->w||y>=m->h||!m->index)return NULL;
    U i=m->index[(size_t)y*m->w+x];
    return i&&i<=m->used?m->tiles+i-1:NULL;
}
