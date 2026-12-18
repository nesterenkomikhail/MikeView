// Stable C boundary for PyGObject. Python never walks C structs or reads
// counters non-atomically while the scanner is working.
#include "Core.h"
#include <stdlib.h>
#include <string.h>

typedef struct { Scan scan; Map map; } Engine;
Engine *mv_new(void){ return calloc(1,sizeof(Engine)); }
void mv_free(Engine *e){ freeMap(&e->map); freeScan(&e->scan); free(e); }
int mv_scan(Engine *e,const char *path){ scanTree(&e->scan,path); return e->scan.failed; }
void mv_stop(Engine *e){ e->scan.cancelled=true; }
uint64_t mv_files(Engine *e){ return e->scan.files; }
uint64_t mv_dirs(Engine *e){ return e->scan.folders; }
uint64_t mv_total(Engine *e){ return e->scan.bytes; }
Node *mv_root(Engine *e){ return e->scan.root; }
unsigned mv_count(Node *n){ return n->n; }
Node *mv_child(Node *n,unsigned i){ return i<n->n?n->child[i]:NULL; }
Node *mv_parent(Node *n){ return n->parent; }
const char *mv_name(Node *n){ return n->name; }
char *mv_path(Node *n){ return nodePath(n); }
void mv_release(char *p){ free(p); }
int mv_kind(Node *n){ return n->package?PROGRAM:n->kind; }
uint64_t mv_size(Node *n){ return n->bytes; }
size_t mv_skips(Engine *e){ return e->scan.skipped; }
const char *mv_skip(Engine *e,size_t i,int *reason,int *err){
    if(i>=e->scan.skipped) return NULL;
    Skip s=e->scan.skips[i]; *reason=s.reason; *err=s.error; return s.path;
}
uint32_t mv_color(unsigned i){ return i<KINDS ? shades[i] : 0; }
uint32_t *mv_render(Engine *e,Node *root,int w,int h,int relief,int filter,int colors){
    return renderMap(&e->map,root,w,h,relief,filter,colors)? e->map.pixels:NULL;
}
// Cairo RGB24 is native endian. GdkPixbuf expects R G B A in memory.
void mv_rgba(Engine *e){
    Map *m=&e->map;
    for(size_t i=0;i<(size_t)m->w*m->h;i++){
        uint32_t v=m->pixels[i];
        unsigned char *p=(unsigned char *)(m->pixels+i);
        p[0]=v>>16; p[1]=v>>8; p[2]=v; p[3]=255;
    }
}
Node *mv_hit(Engine *e,int x,int y){
    Tile *t=tileAt(&e->map,x,y);
    return t?t->node:NULL;
}
Node *mv_area(Engine *e,size_t i,int box[4]){
    if(i>=e->map.areaCount)return NULL;
    Tile a=e->map.areas[i];
    box[0]=a.box.x; box[1]=a.box.y; box[2]=a.box.w; box[3]=a.box.h;
    return a.node;
}
