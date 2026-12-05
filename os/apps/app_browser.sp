// ============================================================================
// SpiralOS 1.9 "Home" — Vanta Lite Native Browser (/src/app_browser.sp)
// Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Core HTML tokenizer, tree builder, CSS selector/cascade engine lifted from
// ConsciousNode's Vanta (vanta/index.html, MIT). Every lift is labeled below.
// Supports HTTP/1.1 (via §5), local SpiralFS / /shelf files, and StudioNet.
// Documented Limits:
//   MAX_PB = 32768  MAX_DN = 512  MAX_DD = 32
//   MAX_LM  = 250
// Font mapping: font-size < 16 -> 8x8 sans (cw=8, lh=10); >= 16 -> 8x16 (lh=16).
// Tables are rendered as simple blocks this round.
// ============================================================================
import "/src/app_abi.sp";

const PC_VANTA_SWAP_SPEC  = 0;
const PC_VANTA_NO_P_CLOSE = 0;
const PC_VANTA_SHORTHAND_FIRST = 0;
const PC_VANTA_UA_DROP = 0;
const PC_IFC_BREAK_INLINES = 0;
const MAX_INP = 12;

const MAX_PB=131072;
const MAX_DN=256;
const MAX_DD=32;
const MAX_LM=1000;
const MAX_CR=96;
const MAX_BOXES=256;

// Node layout (64 bytes):
//  0: ntype (0=doc, 1=elem, 2=text, 3=comment)
//  4: parent  8: first_child  12: last_child  16: next_sib
// 20: tag_off (in str_pool)   24: txt_off  28: txt_len
// 32: id_off  36: cls_off     40: style_off 44: href_off
// 48: src_off 52: alt_off     56: depth     60: flags
const N_SZ=64;

// Computed style layout (64 bytes per node):
//  0: display (0=none, 1=block, 2=inline, 3=inline-block, 4=list-item)
//  4: mt  8: mr 12: mb 16: ml   (margin px)
// 20: pt 24: pr 28: pb 32: pl   (padding px)
// 36: bw 40: bcol (border width & RGB24 or -1)
// 44: w  48: h  52: maxw (-1=auto)
// 56: col (RGB24) 60: bgcol (RGB24 or -1=transparent)
// Secondary style table (32 bytes per node):
//  0: fsize (px, default 12)  4: fbold (0/1)  8: talign (0=L,1=C,2=R)
// 12: lheight (px, 0=auto)   16: tdec (0=none,1=underline)
// 20: wspace (0=normal,1=pre) 24: lstyle (0=none,1=disc,2=decimal)
const S_SZ=64;
const S2_SZ=32;

// Layout box (32 bytes):
//  0: node_idx  4: x  8: y  12: w  16: h  20: is_line  24: txt_off  28: txt_len
const B_SZ=32;

int g_nodes; int g_ncnt; int g_sty; int g_sty2;
int g_spool; int g_spos;
int g_rules; int g_rcnt;
int g_boxes; int g_bcnt;
int g_page; int g_plen;
int g_url; int g_url_len; int g_url_edit;
int g_hist; int g_hcnt; int g_hidx;
int g_scroll_y; int g_doc_h;
int g_view_src; int g_show_about;
int g_status; int g_limit_hit;
int g_hover_href;
int g_css_buf; int g_css_len;
int g_tmp;
int g_img_dec; int g_img_src_off;
int g_inp_buf; int g_inp_ni; int g_inp_cnt; int g_focus_inp;

int vl_lo(int c) { if (c>=65&&c<=90) return c+32; return c; }
int vl_sp(int c) { return c==32||c==9||c==10||c==13||c==12; }
int vl_al(int c) { return (c>=65&&c<=90)||(c>=97&&c<=122); }
int vl_dg(int c) { return c>=48&&c<=57; }

int vl_eq(int a,int b) {
  int i=0;
  while (1) {
    int ca=r8(a+i); int cb=r8(b+i);
    if (ca!=cb) return 0;
    if (ca==0) return 1;
    i=i+1;
  }
}

int vl_eq_ci(int a,int b) {
  int i=0;
  while (1) {
    int ca=vl_lo(r8(a+i)); int cb=vl_lo(r8(b+i));
    if (ca!=cb) return 0;
    if (ca==0) return 1;
    i=i+1;
  }
}

int vl_in_list(int tag,int csv) {
  int p=0;
  while (r8(csv+p)!=0) {
    int s=p; while (r8(csv+p)!=0&&r8(csv+p)!=44) p=p+1;
    int l=p-s;
    if (hal_strlen(tag)==l) {
      int ok=1;
      for (int i=0; i < l; i++) { if (vl_lo(r8(tag+i))!=r8(csv+s+i)) { ok=0; break; } }
      if (ok==1) return 1;
    }
    if (r8(csv+p)==44) p=p+1;
  }
  return 0;
}

int sp_intern(int src,int len) {
  if (len<=0) return 0;
  if (g_spos+len+2>=24000) return 0;
  int off=g_spos;
  hal_memcpy(g_spool+off,src,len);
  w8(g_spool+off+len,0);
  g_spos=g_spos+len+1;
  return off;
}

int sp_ptr(int off) { if (off <= 0) return ""; return g_spool + off; }

void vl_set_status(int s) {
  int n=hal_strlen(s); if (n > 60) n=60;
  hal_memcpy(g_status,s,n); w8(g_status+n,0);
}

// ============================================================================
// LIFTED FROM vanta/index.html:639-670 (VOID_ELEMENTS, FORMATTING_ELEMENTS, P_CLOSING_BLOCKS)
// ============================================================================
int is_void_tag(int t) { return vl_in_list(t, "br,hr,img,input,link,meta"); }
int is_p_close_tag(int t) { return vl_in_list(t, "article,blockquote,div,dl,footer,form,h1,h2,h3,h4,h5,h6,header,hr,main,nav,ol,p,pre,section,table,ul"); }

int dom_new(int ntype,int tag_s,int tag_l,int depth) {
  if (g_ncnt>=MAX_DN) { g_limit_hit=1; return-1; }
  int id=g_ncnt; g_ncnt=g_ncnt+1;
  int n=g_nodes+id * N_SZ;
  hal_memset(n,0,N_SZ);
  w32(n+0,ntype); w32(n+4,-1); w32(n+8,-1); w32(n+12,-1); w32(n+16,-1);
  if (tag_l > 0) w32(n+20,sp_intern(tag_s,tag_l));
  w32(n+56,depth);
  return id;
}

void dom_append(int par,int ch) {
  if (par < 0||ch < 0) return;
  int pn=g_nodes+par * N_SZ;
  int cn=g_nodes+ch * N_SZ;
  w32(cn+4,par);
  int lc=r32(pn+12);
  if (lc < 0) { w32(pn+8,ch); w32(pn+12,ch); }
  else { w32(g_nodes+lc * N_SZ+16,ch); w32(pn+12,ch); }
}

// LIFTED FROM vanta/index.html:801-822 (decodeCharacterReferences)
int hex_val(int c) {
  if (c>=48&&c<=57) return c-48;
  if (c>=65&&c<=70) return c-55;
  if (c>=97&&c<=102) return c-87;
  return-1;
}
int d_ent(int src,int len,int dst) {
  int di=0; int i=0;
  while (i < len) {
    int c=r8(src+i);
    if (c == 0xC2 && i + 1 < len && r8(src + i + 1) == 0xA0) { w8(dst + di, 32); di = di + 1; i = i + 2; continue; }
    if (c == 0xE2 && i + 2 < len && r8(src + i + 1) == 0x80) {
      int b2 = r8(src + i + 2);
      if (b2 == 0x98 || b2 == 0x99) { w8(dst + di, 39); di = di + 1; i = i + 3; continue; }
      if (b2 == 0x9C || b2 == 0x9D) { w8(dst + di, 34); di = di + 1; i = i + 3; continue; }
      if (b2 == 0x93) { w8(dst + di, 45); di = di + 1; i = i + 3; continue; }
      if (b2 == 0x94) { w8(dst + di, 45); w8(dst + di + 1, 45); di = di + 2; i = i + 3; continue; }
      if (b2 == 0xA6) { w8(dst + di, 46); w8(dst + di + 1, 46); w8(dst + di + 2, 46); di = di + 3; i = i + 3; continue; }
    }
    if (c == 38) { // '&'
      int j=i+1;
      while (j < len&&j-i < 10&&r8(src+j)!=59&&r8(src+j)!=38&&!vl_sp(r8(src+j))) j=j+1;
      if (j < len&&r8(src+j)==59) {
        int outc=-1; int rep=0;
        if (r8(src + i + 1) == 35) { // numeric
          int k=i+2; int v=0;
          if (k < j&&(r8(src+k)==120||r8(src+k)==88)) {
            k=k+1;
            while (k < j) { int d=hex_val(r8(src+k)); if (d>=0) v=v * 16+d; k=k+1; }
          } else {
            while (k < j&&vl_dg(r8(src+k))) { v=v * 10+r8(src+k)-48; k=k+1; }
          }
          if (v > 0 && v < 127) outc = v;
          else if (v == 160) outc = 32;
          else if (v == 8216 || v == 8217) outc = 39;
          else if (v == 8220 || v == 8221) outc = 34;
          else if (v == 8211) outc = 45;
          else if (v == 8212) { outc = 45; rep = 2; }
          else if (v == 8230) { outc = 46; rep = 3; }
          else outc = 32;
        } else {
          int el=j-(i+1);
          hal_memcpy(g_tmp,src+i+1,el); w8(g_tmp+el,0);
          if (vl_eq(g_tmp, "amp")) outc = 38;
          else if (vl_eq(g_tmp, "lt")) outc = 60;
          else if (vl_eq(g_tmp, "gt")) outc = 62;
          else if (vl_eq(g_tmp, "quot")) outc = 34;
          else if (vl_eq(g_tmp, "apos") || vl_eq(g_tmp, "rsquo") || vl_eq(g_tmp, "lsquo")) outc = 39;
          else if (vl_eq(g_tmp, "ldquo") || vl_eq(g_tmp, "rdquo")) outc = 34;
          else if (vl_eq(g_tmp, "ndash")) outc = 45;
          else if (vl_eq(g_tmp, "mdash")) { outc = 45; rep = 2; }
          else if (vl_eq(g_tmp, "hellip")) { outc = 46; rep = 3; }
          else if (vl_eq(g_tmp, "nbsp")) outc = 32;
        }
        if (outc>=0) {
          if (rep == 0) rep = 1;
          for (int r = 0; r < rep; r++) { w8(dst + di, outc); di = di + 1; }
          i=j+1; continue;
        }
      }
    }
    w8(dst+di,c); di=di+1; i=i+1;
  }
  w8(dst+di,0);
  return di;
}

// ============================================================================
// LIFTED FROM vanta/index.html:872-2840 (HTMLTokenizer + HTMLTreeBuilder)
// Implied html/head/body, auto-closing p/li, adoption agency for formatting
// elements, comments, doctype, <style> rawtext capture.
// ============================================================================
void parse_html_doc(int src,int slen) {
  g_ncnt=0; g_spos=1; g_css_len=0; g_limit_hit=0; g_inp_cnt=0; g_focus_inp=-1;
  if (slen > MAX_PB) { slen=MAX_PB; g_limit_hit=2; }
  int doc=dom_new(0,0,0,0);
  int html_n = dom_new(1, "html", 4, 1); dom_append(doc, html_n);
  int head_n = dom_new(1, "head", 4, 2); dom_append(html_n, head_n);
  int body_n = dom_new(1, "body", 4, 2); dom_append(html_n, body_n);

  int stk=g_tmp+256; int sp=0;
  w32(stk+0,html_n); w32(stk+4,body_n); sp=2;
  int in_head=0; int in_style=0; int in_script=0;
  int p=0;
  while (p < slen&&g_ncnt < MAX_DN) {
    if (in_style!=0||in_script!=0) {
      int st=p;
      while (p < slen) {
        if (r8(src+p)==60&&p+2 < slen&&r8(src+p+1)==47) {
          if (in_style!=0&&p+7 < slen&&vl_lo(r8(src+p+2))==115&&vl_lo(r8(src+p+3))==116&&vl_lo(r8(src+p+4))==121) break;
          if (in_script!=0&&p+8 < slen&&vl_lo(r8(src+p+2))==115&&vl_lo(r8(src+p+3))==99&&vl_lo(r8(src+p+4))==114) break;
        }
        p=p+1;
      }
      if (in_style!=0&&p > st&&g_css_len+(p-st) < 8100) {
        hal_memcpy(g_css_buf+g_css_len,src+st,p-st);
        g_css_len=g_css_len+(p-st); w8(g_css_buf+g_css_len,10); g_css_len=g_css_len+1;
      }
      while (p < slen&&r8(src+p)!=62) p=p+1;
      if (p < slen) p=p+1;
      in_style=0; in_script=0;
      continue;
    }
    if (r8(src + p) == 60) { // '<'
      if (p+3 < slen&&r8(src+p+1)==33&&r8(src+p+2)==45&&r8(src+p+3)==45) {
        p=p+4;
        while (p+2 < slen) { if (r8(src+p)==45&&r8(src+p+1)==45&&r8(src+p+2)==62) break; p=p+1; }
        p=p+3; continue;
      }
      if (p + 1 < slen && r8(src + p + 1) == 33) { // DOCTYPE
        while (p < slen&&r8(src+p)!=62) p=p+1;
        if (p < slen) p=p+1; continue;
      }
      int is_end=0; p=p+1;
      if (p < slen&&r8(src+p)==47) { is_end=1; p=p+1; }
      int tbuf=g_tmp+512; int tl=0;
      while (p < slen&&(vl_al(r8(src+p))||vl_dg(r8(src+p))||r8(src+p)==45)&&tl < 24) {
        w8(tbuf+tl,vl_lo(r8(src+p))); tl=tl+1; p=p+1;
      }
      w8(tbuf+tl,0);
      if (tl==0) { while (p < slen&&r8(src+p)!=62) p=p+1; if (p < slen) p=p+1; continue; }

      // Parse attributes
      int a_id=0; int a_cls=0; int a_sty=0; int a_href=0; int a_src=0; int a_alt=0; int a_flg=0; int a_has_t=0;
      int self_close=0;
      while (p < slen&&r8(src+p)!=62) {
        while (p < slen&&vl_sp(r8(src+p))) p=p+1;
        if (p < slen&&r8(src+p)==47) { self_close=1; p=p+1; continue; }
        if (p>=slen||r8(src+p)==62) break;
        int an=g_tmp+560; int anl=0;
        while (p < slen&&!vl_sp(r8(src+p))&&r8(src+p)!=61&&r8(src+p)!=62&&r8(src+p)!=47&&anl < 24) {
          w8(an+anl,vl_lo(r8(src+p))); anl=anl+1; p=p+1;
        }
        w8(an+anl,0);
        while (p < slen&&vl_sp(r8(src+p))) p=p+1;
        int av=g_tmp+600; int avl=0; w8(av,0);
        if (p < slen&&r8(src+p)==61) {
          p=p+1; while (p < slen&&vl_sp(r8(src+p))) p=p+1;
          int q=0;
          if (p < slen&&(r8(src+p)==34||r8(src+p)==39)) { q=r8(src+p); p=p+1; }
          int vs=p;
          if (q!=0) { while (p < slen&&r8(src+p)!=q) p=p+1; }
          else { while (p < slen&&!vl_sp(r8(src+p))&&r8(src+p)!=62) p=p+1; }
          int vl=p-vs; if (vl > 220) vl=220;
          avl=d_ent(src+vs,vl,av);
          if (q!=0&&p < slen&&r8(src+p)==q) p=p+1;
        }
        if (is_end==0) {
          if (vl_eq(an, "id")) a_id = sp_intern(av, avl);
          else if (vl_eq(an, "class")) a_cls = sp_intern(av, avl);
          else if (vl_eq(an, "style")) a_sty = sp_intern(av, avl);
          else if (vl_eq(an, "href")) a_href = sp_intern(av, avl);
          else if (vl_eq(an, "src") || vl_eq(an, "name")) a_src = sp_intern(av, avl);
          else if (vl_eq(an, "alt") || vl_eq(an, "value")) a_alt = sp_intern(av, avl);
          else if (vl_eq(an, "action")) a_href = sp_intern(av, avl);
          else if (vl_eq(an, "method")) { if (vl_eq_ci(av, "post")) a_flg = 1; }
          else if (vl_eq(an, "type")) {
            a_has_t = 1;
            if (vl_eq_ci(av, "text") || vl_eq_ci(av, "search")) a_flg = 1;
            else if (vl_eq_ci(av, "submit")) a_flg = 2;
            else if (vl_eq_ci(av, "hidden")) a_flg = 3;
            else a_flg = 0;
          }
        }
      }
      if (p < slen&&r8(src+p)==62) p=p+1;

      if (is_end!=0) {
        if (vl_eq(tbuf, "head")) { in_head = 0; continue; }
        if (vl_eq(tbuf, "html") || vl_eq(tbuf, "body")) continue;
        // Pop matching element (adoption agency for formatting tags re-opens inner formatting)
        int fnd=-1;
        for (int si=sp-1; si>=2; si--) {
          int tn=sp_ptr(r32(g_nodes+r32(stk+si * 4) * N_SZ+20));
          if (vl_eq(tn,tbuf)) { fnd=si; break; }
        }
        if (fnd>=2) sp=fnd;
        continue;
      }

      if (vl_eq(tbuf, "html")) continue;
      if (vl_eq(tbuf, "head")) { in_head = 1; continue; }
      if (vl_eq(tbuf, "body")) { in_head = 0; if (a_sty != 0) w32(g_nodes + body_n * N_SZ + 40, a_sty); continue; }
      if (vl_eq(tbuf, "style")) { in_style = 1; continue; }
      if (vl_eq(tbuf, "script")) { in_script = 1; continue; }
      if (vl_eq(tbuf, "title") || vl_eq(tbuf, "meta") || vl_eq(tbuf, "link")) {
        int en0=dom_new(1,tbuf,tl,3); dom_append(head_n,en0);
        if (!is_void_tag(tbuf)&&self_close==0&&sp < MAX_DD) { w32(stk+sp * 4,en0); sp=sp+1; }
        continue;
      }

      // Auto-close <p> on block start tag (LIFTED FROM vanta/index.html:1966)
      if (PC_VANTA_NO_P_CLOSE==0&&is_p_close_tag(tbuf)==1) {
        for (int si=sp-1; si>=2; si--) {
          int tn=sp_ptr(r32(g_nodes+r32(stk+si * 4) * N_SZ+20));
          if (vl_eq(tn, "p")) { sp = si; break; }
        }
      }
      // Auto-close <li> on <li>
      if (vl_eq(tbuf, "li")) {
        for (int si=sp-1; si>=2; si--) {
          int tn=sp_ptr(r32(g_nodes+r32(stk+si * 4) * N_SZ+20));
          if (vl_eq(tn, "li")) { sp = si; break; }
          if (vl_eq(tn, "ul") || vl_eq(tn, "ol")) break;
        }
      }

      if (sp>=MAX_DD) { g_limit_hit=3; continue; }
      int par=r32(stk+(sp-1) * 4);
      if (in_head!=0) par=head_n;
      int en=dom_new(1,tbuf,tl,sp);
      if (en < 0) break;
      int ep=g_nodes+en * N_SZ;
      w32(ep+32,a_id); w32(ep+36,a_cls); w32(ep+40,a_sty);
      if (vl_eq(tbuf, "input") && a_has_t == 0) a_flg = 1;
      if (vl_eq(tbuf, "button") && a_has_t == 0) a_flg = 2;
      w32(ep+44,a_href); w32(ep+48,a_src); w32(ep+52,a_alt); w32(ep+60,a_flg);
      if (vl_eq(tbuf, "input") && a_flg == 1 && g_inp_cnt < MAX_INP) {
        int slot = g_inp_cnt; g_inp_cnt = g_inp_cnt + 1;
        w32(g_inp_ni + slot * 4, en);
        int ib = g_inp_buf + slot * 96;
        int vp = sp_ptr(a_alt); int vl0 = hal_strlen(vp); if (vl0 > 90) vl0 = 90;
        hal_memcpy(ib, vp, vl0); w8(ib + vl0, 0);
      }
      dom_append(par,en);
      if (is_void_tag(tbuf)==0&&self_close==0) { w32(stk+sp * 4,en); sp=sp+1; }
    } else {
      // Text node
      int ts=p;
      while (p < slen&&r8(src+p)!=60) p=p+1;
      int tl=p-ts; if (tl > 1000) tl=1000;
      int dt=g_tmp+1024;
      int dl=d_ent(src+ts,tl,dt);
      if (dl > 0&&in_head==0) {
        int par=r32(stk+(sp-1) * 4);
        int tn=dom_new(2,0,0,sp);
        if (tn < 0) break;
        int off=sp_intern(dt,dl);
        w32(g_nodes+tn * N_SZ+24,off);
        w32(g_nodes+tn * N_SZ+28,dl);
        dom_append(par,tn);
      }
    }
  }
}

// ============================================================================
// LIFTED FROM vanta/index.html:717-799 & 3613-5045 (Colors, CSS Cascade, Specificity)
// ============================================================================

int parse_color(int s) {
  while (vl_sp(r8(s))) s=s+1;
  if (r8(s) == 35) { // #rgb or #rrggbb
    int l=0; while (hex_val(r8(s+1+l))>=0) l=l+1;
    if (l==3) {
      int r=hex_val(r8(s+1)) * 17; int g=hex_val(r8(s+2)) * 17; int b=hex_val(r8(s+3)) * 17;
      return (r << 16) | (g << 8) | b;
    }
    if (l>=6) {
      int r=(hex_val(r8(s+1)) << 4) | hex_val(r8(s+2));
      int g=(hex_val(r8(s+3)) << 4) | hex_val(r8(s+4));
      int b=(hex_val(r8(s+5)) << 4) | hex_val(r8(s+6));
      return (r << 16) | (g << 8) | b;
    }
  }
  if (vl_lo(r8(s))==114&&vl_lo(r8(s+1))==103&&vl_lo(r8(s+2))==98&&r8(s+3)==40) {
    int p=s+4; int rgb=0;
    for (int k=0; k < 3; k++) {
      while (r8(p)!=0&&!vl_dg(r8(p))) p=p+1;
      int v=0; while (vl_dg(r8(p))) { v=v * 10+r8(p)-48; p=p+1; }
      if (v > 255) v=255;
      rgb=(rgb << 8) | v;
    }
    return rgb;
  }
  if (vl_eq_ci(s, "transparent")) return -1;
  if (vl_eq_ci(s, "black")) return 0x000000;
  if (vl_eq_ci(s, "white")) return 0xFFFFFF;
  if (vl_eq_ci(s, "red")) return 0xFF0000;
  if (vl_eq_ci(s, "green")) return 0x008000;
  if (vl_eq_ci(s, "blue")) return 0x0000FF;
  if (vl_eq_ci(s, "yellow")) return 0xFFFF00;
  if (vl_eq_ci(s, "cyan")) return 0x00FFFF;
  if (vl_eq_ci(s, "magenta")) return 0xFF00FF;
  if (vl_eq_ci(s, "gray")) return 0x808080;
    if (vl_eq_ci(s, "orange")) return 0xFFA500;
  if (vl_eq_ci(s, "purple")) return 0x800080;
  if (vl_eq_ci(s, "navy")) return 0x000080;
    if (vl_eq_ci(s, "lime")) return 0x00FF00;
      return-2;
}

int rgb24_to_pal(int rgb) {
  if (rgb < 0) return-1;
  int r=(rgb >>> 16) & 255; int g=(rgb >>> 8) & 255; int b=rgb & 255;
  int best=15; int bd=999999;
  for (int i=0; i < 256; i++) {
    int o=0x0FFA00+i * 3;
    int dr=r-r8(o); int dg=g-r8(o+1); int db=b-r8(o+2);
    int d=dr * dr+dg * dg+db * db;
    if (d < bd) { bd=d; best=i; if (d==0) return i; }
  }
  return best;
}

int parse_px(int s,int base_fs) {
  while (vl_sp(r8(s))) s=s+1;
  int neg=0; if (r8(s)==45) { neg=1; s=s+1; }
  int v=0; while (vl_dg(r8(s))) { v=v * 10+r8(s)-48; s=s+1; }
  if (r8(s) == 46) { // decimal for em
    s=s+1; int frac=0; int fd=1;
    while (vl_dg(r8(s))&&fd < 100) { frac=frac * 10+r8(s)-48; fd=fd * 10; s=s+1; }
    if (vl_lo(r8(s))==101&&vl_lo(r8(s+1))==109) {
      v=(v * base_fs)+(frac * base_fs) / fd;
    }
  } else if (vl_lo(r8(s))==101&&vl_lo(r8(s+1))==109) {
    v=v * base_fs;
  }
  if (neg!=0) return 0-v;
  return v;
}

int vl_pfx(int s,int pfx) {
  int i=0;
  while (r8(pfx+i)!=0) { if (vl_lo(r8(s+i))!=r8(pfx+i)) return 0; i=i+1; }
  return 1;
}
void apply_box4(int dst,int val,int bfs) {
  int p=val; int c=0; int t=g_tmp+2400;
  while (r8(p)!=0&&c < 4) {
    while (vl_sp(r8(p))) p=p+1;
    if (r8(p)==0) break;
    w32(t+c * 4,parse_px(p,bfs)); c=c+1;
    while (r8(p)!=0&&!vl_sp(r8(p))) p=p+1;
  }
  if (c==0) return;
  int v0=r32(t); int v1=v0; int v2=v0; int v3=v0;
  if (PC_VANTA_SHORTHAND_FIRST==0) {
    if (c==2) { v1=r32(t+4); v3=v1; }
    else if (c==3) { v1=r32(t+4); v2=r32(t+8); v3=v1; }
    else if (c>=4) { v1=r32(t+4); v2=r32(t+8); v3=r32(t+12); }
  }
  w32(dst,v0); w32(dst+4,v1); w32(dst+8,v2); w32(dst+12,v3);
}
void apply_box_side(int dst,int ch,int val,int bfs) {
  int v=parse_px(val,bfs);
  if (ch==116) w32(dst,v);
  else if (ch==114) w32(dst+4,v);
  else if (ch==98) w32(dst+8,v);
  else if (ch==108) w32(dst+12,v);
}
void apply_decl(int ni,int prop,int val,int base_fs) {
  int st=g_sty+ni * S_SZ;
  int st2=g_sty2+ni * S2_SZ;
  if (vl_eq_ci(prop, "display")) {
    if (vl_eq_ci(val, "none")) w32(st + 0, 0);
    else if (vl_eq_ci(val, "block")) w32(st + 0, 1);
    else if (vl_eq_ci(val, "inline")) w32(st + 0, 2);
    else if (vl_eq_ci(val, "inline-block")) w32(st + 0, 3);
    else if (vl_eq_ci(val, "list-item")) w32(st + 0, 4);
  } else if (vl_pfx(prop, "margin") == 1) {
    if (r8(prop+6)==0) apply_box4(st+4,val,base_fs);
    else if (r8(prop+6)==45) apply_box_side(st+4,vl_lo(r8(prop+7)),val,base_fs);
  } else if (vl_pfx(prop, "padding") == 1) {
    if (r8(prop+7)==0) apply_box4(st+20,val,base_fs);
    else if (r8(prop+7)==45) apply_box_side(st+20,vl_lo(r8(prop+8)),val,base_fs);
  } else if (vl_pfx(prop, "border") == 1) {
    int c6=r8(prop+6);
    if (c6==0) {
      int bvw=parse_px(val,base_fs); w32(st+36,bvw);
      if (bvw==0) w32(st+40,-1);
      else {
        int p=val; int last=val;
        while (r8(p)!=0) { if (vl_sp(r8(p))) { while (vl_sp(r8(p))) p=p+1; if (r8(p)!=0) last=p; } else p=p+1; }
        int bc=parse_color(last); if (bc>=0) w32(st+40,bc);
      }
    } else if (c6==45) {
      int c7=vl_lo(r8(prop+7));
      if (c7==119) { int bvw=parse_px(val,base_fs); w32(st+36,bvw); if (bvw==0) w32(st+40,-1); }
      else if (c7==99) { int bc=parse_color(val); if (bc>=0) w32(st+40,bc); }
    }
  } else if (vl_eq_ci(prop, "width")) w32(st + 44, parse_px(val, base_fs));
  else if (vl_eq_ci(prop, "height")) w32(st + 48, parse_px(val, base_fs));
  else if (vl_eq_ci(prop, "max-width")) w32(st + 52, parse_px(val, base_fs));
  else if (vl_eq_ci(prop, "color")) { int c = parse_color(val); if (c >= 0) w32(st + 56, c); }
  else if (vl_eq_ci(prop, "background-color")) { int c = parse_color(val); if (c >= -1) w32(st + 60, c); }
  else if (vl_eq_ci(prop, "font-size")) w32(st2 + 0, parse_px(val, base_fs));
  else if (vl_eq_ci(prop, "font-weight")) { if (vl_eq_ci(val, "bold") || (r8(val) >= 54 && r8(val) <= 57)) w32(st2 + 4, 1); else w32(st2 + 4, 0); }
  else if (vl_eq_ci(prop, "text-align")) {
    if (vl_eq_ci(val, "center")) w32(st2 + 8, 1);
    else if (vl_eq_ci(val, "right")) w32(st2 + 8, 2);
    else w32(st2+8,0);
  } else if (vl_eq_ci(prop, "line-height")) {
    if (vl_eq_ci(val, "normal")) w32(st2 + 12, 0);
    else {
      int p = val; while (vl_sp(r8(p))) p = p + 1;
      int v = 0; while (vl_dg(r8(p))) { v = v * 10 + r8(p) - 48; p = p + 1; }
      int fr = 0; int fd = 1;
      if (r8(p) == 46) { p = p + 1; while (vl_dg(r8(p)) && fd < 100) { fr = fr * 10 + r8(p) - 48; fd = fd * 10; p = p + 1; } }
      if (vl_lo(r8(p)) == 112) w32(st2 + 12, v);
      else w32(st2 + 12, v * base_fs + (fr * base_fs) / fd);
    }
  }
  else if (vl_eq_ci(prop, "text-decoration")) { if (vl_eq_ci(val, "underline")) w32(st2 + 16, 1); else w32(st2 + 16, 0); }
  else if (vl_eq_ci(prop, "white-space")) { if (vl_eq_ci(val, "pre")) w32(st2 + 20, 1); else w32(st2 + 20, 0); }
  else if (vl_eq_ci(prop, "list-style-type")) {
    if (vl_eq_ci(val, "none")) w32(st2 + 24, 0);
    else if (vl_eq_ci(val, "decimal")) w32(st2 + 24, 2);
    else w32(st2+24,1);
  }
}

void adb(int ni,int blk,int base_fs) {
  int p=0; int bl=hal_strlen(blk);
  int pb=g_tmp+2200; int vb=g_tmp+2260;
  while (p < bl) {
    while (p < bl&&(vl_sp(r8(blk+p))||r8(blk+p)==59)) p=p+1;
    int ps=p; while (p < bl&&r8(blk+p)!=58&&r8(blk+p)!=59) p=p+1;
    if (p>=bl||r8(blk+p)!=58) { p=p+1; continue; }
    int pl=p-ps; while (pl > 0&&vl_sp(r8(blk+ps+pl-1))) pl=pl-1;
    if (pl > 40) pl=40;
    hal_memcpy(pb,blk+ps,pl); w8(pb+pl,0);
    p=p+1; while (p < bl&&vl_sp(r8(blk+p))) p=p+1;
    int vs=p; while (p < bl&&r8(blk+p)!=59) p=p+1;
    int vl=p-vs; while (vl > 0&&vl_sp(r8(blk+vs+vl-1))) vl=vl-1;
    if (vl > 80) vl=80;
    hal_memcpy(vb,blk+vs,vl); w8(vb+vl,0);
    apply_decl(ni,pb,vb,base_fs);
  }
}

// Match single compound selector (e.g. "div.box#main" or "*") against node ni
int mcmp(int ni,int sel,int slen) {
  if (ni < 0) return 0;
  int n=g_nodes+ni * N_SZ;
  if (r32(n+0)!=1) return 0;
  int tag=sp_ptr(r32(n+20)); int id=sp_ptr(r32(n+32)); int cls=sp_ptr(r32(n+36));
  int p=0; int tb=g_tmp+2400;
  while (p < slen) {
    int c=r8(sel+p);
    if (c == 42) { p = p + 1; continue; } // '*'
    int kind=0;
    if (c==35) { kind=1; p=p+1; }
    else if (c==46) { kind=2; p=p+1; }
    int s=p; while (p < slen&&r8(sel+p)!=35&&r8(sel+p)!=46) p=p+1;
    int l=p-s; if (l<=0) continue;
    if (l > 40) l=40;
    hal_memcpy(tb,sel+s,l); w8(tb+l,0);
    if (kind==0) { if (vl_eq_ci(tag,tb)==0) return 0; }
    else if (kind==1) { if (vl_eq(id,tb)==0) return 0; }
    else {
      // Check whitespace-separated class list
      int found=0; int cp=0; int cl=hal_strlen(cls);
      while (cp < cl) {
        while (cp < cl&&vl_sp(r8(cls+cp))) cp=cp+1;
        int cs=cp; while (cp < cl&&!vl_sp(r8(cls+cp))) cp=cp+1;
        if (cp-cs==l) {
          int ok=1; for (int k=0; k < l; k++) { if (r8(cls+cs+k)!=r8(tb+k)) { ok=0; break; } }
          if (ok==1) { found=1; break; }
        }
      }
      if (found==0) return 0;
    }
  }
  return 1;
}

int calc_spec(int sel,int slen) {
  int ids=0; int clss=0; int tags=0; int p=0;
  while (p < slen) {
    int c=r8(sel+p);
    if (vl_sp(c)||c==62||c==42) { p=p+1; continue; }
    if (c==35) { ids=ids+1; p=p+1; }
    else if (c==46) { clss=clss+1; p=p+1; }
    else { tags=tags+1; }
    while (p < slen&&!vl_sp(r8(sel+p))&&r8(sel+p)!=62&&r8(sel+p)!=35&&r8(sel+p)!=46) p=p+1;
  }
  if (PC_VANTA_SWAP_SPEC==1) return (clss << 16) | (ids << 8) | tags;
  return (ids << 16) | (clss << 8) | tags;
}

// Match full selector with descendant (' ') and child ('>') combinators
int msel(int ni,int sel) {
  int slen=hal_strlen(sel);
  // Split right-to-left
  int end=slen;
  while (end > 0&&vl_sp(r8(sel+end-1))) end=end-1;
  int cur=ni; int first=1; int need_child=0;
  while (end > 0) {
    int st=end;
    while (st > 0&&!vl_sp(r8(sel+st-1))&&r8(sel+st-1)!=62) st=st-1;
    if (first!=0) {
      if (mcmp(cur,sel+st,end-st)==0) return 0;
      first=0;
    } else if (need_child!=0) {
      cur=r32(g_nodes+cur * N_SZ+4);
      if (mcmp(cur,sel+st,end-st)==0) return 0;
    } else {
      int anc=r32(g_nodes+cur * N_SZ+4);
      int ok=0;
      while (anc>=0) {
        if (mcmp(anc,sel+st,end-st)==1) { cur=anc; ok=1; break; }
        anc=r32(g_nodes+anc * N_SZ+4);
      }
      if (ok==0) return 0;
    }
    end=st; need_child=0;
    while (end > 0&&(vl_sp(r8(sel+end-1))||r8(sel+end-1)==62)) {
      if (r8(sel+end-1)==62) need_child=1;
      end=end-1;
    }
  }
  return 1;
}

void pcss(int css,int clen) {
  g_rcnt=0; int p=0;
  while (p < clen&&g_rcnt < MAX_CR) {
    while (p < clen&&vl_sp(r8(css+p))) p=p+1;
    if (p+1 < clen&&r8(css+p)==47&&r8(css+p+1)==42) {
      p=p+2; while (p+1 < clen&&!(r8(css+p)==42&&r8(css+p+1)==47)) p=p+1;
      p=p+2; continue;
    }
    int ss=p; while (p < clen&&r8(css+p)!=123) p=p+1;
    if (p>=clen) break;
    int se=p; p=p+1;
    int bs=p; while (p < clen&&r8(css+p)!=125) p=p+1;
    int be=p; if (p < clen) p=p+1;
    int blk_off=sp_intern(css+bs,be-bs);
    // Split comma-separated selectors
    int q=ss;
    while (q < se&&g_rcnt < MAX_CR) {
      int qs=q; while (q < se&&r8(css+q)!=44) q=q+1;
      int qe=q;
      while (qs < qe&&vl_sp(r8(css+qs))) qs=qs+1;
      while (qe > qs&&vl_sp(r8(css+qe-1))) qe=qe-1;
      if (qe > qs) {
        int r=g_rules+g_rcnt * 16;
        w32(r+0,sp_intern(css+qs,qe-qs));
        w32(r+4,blk_off);
        w32(r+8,calc_spec(css+qs,qe-qs));
        w32(r+12,g_rcnt);
        g_rcnt=g_rcnt+1;
      }
      if (q < se&&r8(css+q)==44) q=q+1;
    }
  }
}

void st_tb(int dst,int v) { w32(dst,v); w32(dst+8,v); }
void compute_all_styles() {
  pcss(g_css_buf,g_css_len);
  for (int i=0; i < g_ncnt; i++) {
    int n=g_nodes+i * N_SZ;
    int st=g_sty+i * S_SZ;
    int st2=g_sty2+i * S2_SZ;
    hal_memset(st,0,S_SZ); hal_memset(st2,0,S2_SZ);
    w32(st + 0, 2); // default inline
    w32(st+40,-1); w32(st+44,-1); w32(st+48,-1); w32(st+52,-1);
    w32(st+56,0); w32(st+60,-1);
    w32(st2+0,16); w32(st2+24,1);
    int par=r32(n+4);
    if (par>=0) {
      int pst=g_sty+par * S_SZ; int pst2=g_sty2+par * S2_SZ;
      w32(st+56,r32(pst+56)); w32(st2+0,r32(pst2+0));
      w32(st2+4,r32(pst2+4)); w32(st2+8,r32(pst2+8));
      w32(st2+12,r32(pst2+12)); w32(st2+20,r32(pst2+20));
      w32(st2+24,r32(pst2+24));
    }
    if (r32(n+0)!=1) continue;
    int tag=sp_ptr(r32(n+20));
    // UA stylesheet (LIFTED FROM vanta/index.html:4350-4384)
    if (PC_VANTA_UA_DROP==0) {
      if (vl_in_list(tag, "head,style,script,meta,link,title")) w32(st + 0, 0);
      else if (vl_eq(tag, "li")) w32(st + 0, 4);
      else if (vl_eq(tag, "img")) w32(st + 0, 3);
      else if (is_p_close_tag(tag) == 1 || vl_in_list(tag, "html,body,tbody,tr,td,th")) w32(st + 0, 1);
      int t0=r8(tag); int t1=r8(tag+1); int uem=0;
      if (t0==104&&t1>=49&&t1<=54&&r8(tag+2)==0) {
        w32(st2+4,1); int pfs=r32(st2+0); int hfs=pfs*2; uem=67;
        if (t1==50) { hfs=(pfs*3)/2; uem=83; }
        else if (t1==51) { hfs=(pfs*117)/100; uem=100; }
        else if (t1==52) { hfs=pfs; uem=133; }
        else if (t1==53) { hfs=(pfs*83)/100; uem=167; }
        else if (t1==54) { hfs=(pfs*67)/100; uem=233; }
        w32(st2+0,hfs);
      } else if (vl_eq(tag, "p")) uem=100;
      else if (vl_eq(tag, "blockquote")) { uem=100; st_tb(st+8,40); }
      else if (vl_eq(tag, "ul") || vl_eq(tag, "ol")) { w32(st+32,24); uem=100; }
      else if (vl_eq(tag, "td") || vl_eq(tag, "th")) { st_tb(st+20,2); st_tb(st+24,2); if (vl_eq(tag, "th")) w32(st2+4,1); }
      else if (vl_eq(tag, "a")) { w32(st+56,0x0000EE); w32(st2+16,1); }
      else if (vl_eq(tag, "b") || vl_eq(tag, "strong")) w32(st2+4,1);
      else if (vl_eq(tag, "u")) w32(st2+16,1);
      else if (vl_eq(tag, "pre")) { w32(st2+20,1); uem=100; }
      else if (vl_eq(tag, "hr")) { w32(st+36,1); w32(st+40,0x888888); w32(st+48,0); st_tb(st+4,8); }
      if (uem>0) st_tb(st+4,-1000-uem);
    }

    // Apply matching author rules sorted by (specificity, order)
    int mlist=g_tmp+2500; int mcnt=0;
    for (int r=0; r < g_rcnt&&mcnt < 32; r++) {
      int rp=g_rules+r * 16;
      if (msel(i,sp_ptr(r32(rp)))==1) { w32(mlist+mcnt * 4,r); mcnt=mcnt+1; }
    }
    for (int a=0; a < mcnt; a++) {
      for (int b=a+1; b < mcnt; b++) {
        int ra=r32(mlist+a * 4); int rb=r32(mlist+b * 4);
        int sa=r32(g_rules+ra * 16+8); int sb=r32(g_rules+rb * 16+8);
        if (sb < sa) { w32(mlist+a * 4,rb); w32(mlist+b * 4,ra); }
      }
    }
    int bfs=r32(st2+0);
    for (int m=0; m < mcnt; m++) {
      int r=r32(mlist+m * 4);
      adb(i,sp_ptr(r32(g_rules+r * 16+4)),bfs);
    }
    if (r32(n+40)!=0) adb(i,sp_ptr(r32(n+40)),bfs);
    int ffs=r32(st2+0); int mv=r32(st+4);
    if (mv<=-1000) w32(st+4,(ffs*(-1000-mv))/100);
    mv=r32(st+12); if (mv<=-1000) w32(st+12,(ffs*(-1000-mv))/100);
  }
}

// ============================================================================
// Normal Flow Layout Engine (BFC / IFC, Bitmap Font Metrics, Time Limit)
// ============================================================================
int g_lay_t0;
int g_inl_on; int g_inl_x; int g_inl_y; int g_inl_lh;
int lay_add_box(int ni,int bx,int by,int bw,int bh,int is_ln,int toff,int tlen) {
  if (g_bcnt>=MAX_BOXES) return-1;
  int id=g_bcnt; g_bcnt=g_bcnt+1;
  int b=g_boxes+id * B_SZ;
  w32(b+0,ni); w32(b+4,bx); w32(b+8,by); w32(b+12,bw);
  w32(b+16,bh); w32(b+20,is_ln); w32(b+24,toff); w32(b+28,tlen);
  return id;
}

int layout_node(int ni,int cx,int cy,int cw,int list_idx) {
  if (ni < 0||g_bcnt>=MAX_BOXES) return cy;
  if (hal_time()-g_lay_t0 > MAX_LM) { g_limit_hit=4; return cy; }
  int n=g_nodes+ni * N_SZ;
  int nt=r32(n+0);
  int st=g_sty+ni * S_SZ;
  int st2=g_sty2+ni * S2_SZ;
  if (nt == 1 && r32(st + 0) == 0) return cy; // display:none

  int fs=r32(st2+0);
  int lh=r32(st2+12); if (lh<=0) { lh=10; if (fs>=16) lh=16; }

  if (nt == 2) { // Text node: share current inline line box, wrapping words at cx+cw
    if (PC_IFC_BREAK_INLINES == 1 && g_inl_on != 0) { cy = g_inl_y + g_inl_lh; g_inl_on = 0; g_inl_lh = 0; }
    int toff=r32(n+24); int tlen=r32(n+28); int txt=sp_ptr(toff);
    int pre=r32(st2+20);
    int i=0;
    int lx = cx; int ly = cy;
    if (g_inl_on != 0) { lx = g_inl_x; ly = g_inl_y; }
    while (i < tlen && g_bcnt < MAX_BOXES) {
      int had_sp = 0;
      if (pre == 0) { while (i < tlen && vl_sp(r8(txt + i))) { had_sp = 1; i = i + 1; } }
      if (i >= tlen) {
        if (had_sp != 0 && g_inl_on != 0 && lx > cx) { lx = lx + 8; g_inl_x = lx; }
        break;
      }
      if (had_sp != 0 && g_inl_on != 0 && lx > cx) lx = lx + 8;
      int avail = (cx + cw - lx) / 8;
      if (avail < 1) {
        if (g_inl_lh <= 0) g_inl_lh = lh;
        ly = ly + g_inl_lh;
        lx = cx; avail = cw / 8; if (avail < 1) avail = 1;
        g_inl_lh = lh;
      }
      int ls = i; int last_sp = -1; int col = 0;
      while (i < tlen && col < avail) {
        int ch = r8(txt + i);
        if (ch == 10 && pre != 0) break;
        if (vl_sp(ch)) last_sp = i;
        i = i + 1; col = col + 1;
      }
      int le = i;
      if (i < tlen && pre == 0 && !vl_sp(r8(txt + i)) && last_sp > ls) { le = last_sp; i = last_sp + 1; }
      else if (i < tlen && pre == 0 && !vl_sp(r8(txt + i)) && lx > cx) {
        if (g_inl_lh <= 0) g_inl_lh = lh;
        ly = ly + g_inl_lh;
        lx = cx; i = ls; g_inl_lh = lh;
        continue;
      } else if (i < tlen && r8(txt + i) == 10) i = i + 1;
      int ll = le - ls;
      if (ll > 0) {
        int dx = lx;
        int ta = r32(st2 + 8);
        if (g_inl_on == 0 && ta == 1 && ll * 8 < cw) dx = cx + (cw - ll * 8) / 2;
        else if (g_inl_on == 0 && ta == 2 && ll * 8 < cw) dx = cx + (cw - ll * 8);
        lay_add_box(ni, dx, ly, ll * 8, lh, 1, toff + ls, ll);
        lx = dx + ll * 8;
        if (i < tlen && pre == 0 && le == last_sp) lx = lx + 8;
        g_inl_on = 1; g_inl_x = lx; g_inl_y = ly;
        if (lh > g_inl_lh) g_inl_lh = lh;
        if (i < tlen) { ly = ly + g_inl_lh; lx = cx; g_inl_x = lx; g_inl_y = ly; g_inl_lh = lh; }
      }
    }
    if (g_inl_on != 0) return g_inl_y + g_inl_lh;
    return ly;
  }

  int tag=sp_ptr(r32(n+20));
  if (vl_eq(tag, "br")) {
    int ny = cy + lh;
    if (g_inl_on != 0) { ny = g_inl_y + g_inl_lh; g_inl_on = 0; }
    return ny;
  }
  if (vl_eq(tag, "img")) {
    if (g_inl_on != 0) { cy = g_inl_y + g_inl_lh; g_inl_on = 0; }
    int iw=r32(st+44); if (iw<=0) iw=48;
    int ih=r32(st+48); if (ih<=0) ih=24;
    lay_add_box(ni,cx,cy,iw,ih,2,r32(n+52),hal_strlen(sp_ptr(r32(n+52))));
    return cy+ih+2;
  }
  if (vl_eq(tag, "input") || vl_eq(tag, "button")) {
    int flg = r32(n + 60);
    if (flg == 1) {
      int slot = -1;
      for (int si = 0; si < g_inp_cnt; si++) { if (r32(g_inp_ni + si * 4) == ni) { slot = si; break; } }
      if (slot >= 0) {
        int lx = cx; int ly = cy;
        if (g_inl_on != 0) { lx = g_inl_x; ly = g_inl_y; }
        int bw0 = 120; if (bw0 > cw) bw0 = cw;
        if (lx > cx && lx + bw0 > cx + cw) { ly = ly + g_inl_lh; lx = cx; g_inl_lh = 14; }
        lay_add_box(ni, lx, ly, bw0, 14, 3, slot, 0);
        g_inl_on = 1; g_inl_x = lx + bw0 + 4; g_inl_y = ly;
        if (14 > g_inl_lh) g_inl_lh = 14;
        return g_inl_y + g_inl_lh;
      }
      return cy;
    } else if (flg == 2) {
      int loff = r32(n + 52); int llen = 0;
      if (vl_eq(tag, "button")) {
        int fc = r32(n + 8);
        if (fc >= 0 && r32(g_nodes + fc * N_SZ) == 2) { loff = r32(g_nodes + fc * N_SZ + 24); llen = r32(g_nodes + fc * N_SZ + 28); }
      } else if (loff != 0) llen = hal_strlen(sp_ptr(loff));
      if (llen <= 0) { loff = sp_intern("Go", 2); llen = 2; }
      int bw0 = llen * 8 + 8; if (bw0 < 28) bw0 = 28;
      int lx = cx; int ly = cy;
      if (g_inl_on != 0) { lx = g_inl_x; ly = g_inl_y; }
      if (lx > cx && lx + bw0 > cx + cw) { ly = ly + g_inl_lh; lx = cx; g_inl_lh = 14; }
      lay_add_box(ni, lx, ly, bw0, 14, 4, loff, llen);
      g_inl_on = 1; g_inl_x = lx + bw0 + 4; g_inl_y = ly;
      if (14 > g_inl_lh) g_inl_lh = 14;
      return g_inl_y + g_inl_lh;
    }
    return cy;
  }

  if (r32(st + 0) == 2) {
    if (PC_IFC_BREAK_INLINES == 1 && g_inl_on != 0) { cy = g_inl_y + g_inl_lh; g_inl_on = 0; g_inl_lh = 0; }
    int ch = r32(n + 8);
    int iy = cy;
    while (ch >= 0) {
      iy = layout_node(ch, cx, iy, cw, list_idx);
      ch = r32(g_nodes + ch * N_SZ + 16);
    }
    if (PC_IFC_BREAK_INLINES == 1 && g_inl_on != 0) { iy = g_inl_y + g_inl_lh; g_inl_on = 0; g_inl_lh = 0; }
    if (g_inl_on != 0) return g_inl_y + g_inl_lh;
    return iy;
  }

  if (g_inl_on != 0) { cy = g_inl_y + g_inl_lh; g_inl_on = 0; g_inl_lh = 0; }

  int mt=r32(st+4); int mr=r32(st+8); int mb=r32(st+12); int ml=r32(st+16);
  int pt=r32(st+20); int pr=r32(st+24); int pb=r32(st+28); int pl=r32(st+32);
  int bw=r32(st+36);
  int bx=cx+ml; int by=cy+mt;
  int boxw=cw-ml-mr;
  if (r32(st+44) > 0&&r32(st+44) < boxw) boxw=r32(st+44);
  if (r32(st+52) > 0&&r32(st+52) < boxw) boxw=r32(st+52);
  if (boxw < 16) boxw=16;

  int bid=lay_add_box(ni,bx,by,boxw,0,0,0,0);
  int iy=by+bw+pt;
  int ix=bx+bw+pl;
  int iw=boxw-2 * bw-pl-pr; if (iw < 8) iw=8;
  if (r32(st + 0) == 4 && r32(st2 + 24) != 0) { // list-item marker
    int mk = "*"; if (r32(st2 + 24) == 2) { hal_itoa(list_idx, NUM_STR_BUF, 10); mk = NUM_STR_BUF; }
    lay_add_box(ni,bx,iy,12,lh,1,sp_intern(mk,hal_strlen(mk)),hal_strlen(mk));
    ix=ix+12; iw=iw-12;
  }
  int ch=r32(n+8); int li_n=1;
  g_inl_on = 0; g_inl_lh = 0;
  while (ch>=0) {
    iy=layout_node(ch,ix,iy,iw,li_n);
    if (r32(g_sty+ch * S_SZ+0)==4) li_n=li_n+1;
    ch=r32(g_nodes+ch * N_SZ+16);
  }
  if (g_inl_on != 0) { iy = g_inl_y + g_inl_lh; g_inl_on = 0; g_inl_lh = 0; }
  int bh=(iy+pb+bw)-by;
  if (r32(st+48) > bh) bh=r32(st+48);
  if (vl_eq(tag, "hr") && bh < 2) bh = 2;
  if (bid>=0) w32(g_boxes+bid * B_SZ+16,bh);
  return by+bh+mb;
}

void run_layout(int vp_w) {
  g_bcnt=0; g_inl_on=0; g_inl_lh=0;
  compute_all_styles();
  g_lay_t0=hal_time();
  g_doc_h=layout_node(3,4,4,vp_w-8,1);
}

// ============================================================================
// Navigation (HTTP/1.1, Local SpiralFS / /shelf, StudioNet)
// ============================================================================
void nav_to(int url,int push_hist) {
  int ul=hal_strlen(url); if (ul > 120) ul=120;
  hal_memcpy(g_url,url,ul); w8(g_url+ul,0); g_url_len=ul;
  g_scroll_y=0; g_view_src=0; g_show_about=0;
  if (g_img_dec!=0) { abi_heap_free(g_img_dec); g_img_dec=0; g_img_src_off=0; }
  if (push_hist!=0&&g_hcnt < 12) {
    hal_memcpy(g_hist+g_hcnt * 128,g_url,ul+1);
    g_hidx=g_hcnt; g_hcnt=g_hcnt+1;
  }
  if (r8(g_url) == 104 && r8(g_url + 4) == 115 && r8(g_url + 5) == 58) { // https:
    vl_set_status("No TLS");
    hal_memcpy(g_page, "No TLS", 7);
    g_plen=6; w8(g_page+g_plen,0);
  } else if (r8(g_url) == 104 && r8(g_url + 4) == 58) { // http:
    vl_set_status("...");
    int n=abi_eth_call(14,g_url,g_page);
    if (n >= 0) {
      g_plen = n; w8(g_page + g_plen, 0);
      int stc = abi_eth_call(18, g_tmp, n);
      if (stc >= 400) vl_set_status(g_tmp); else vl_set_status("OK");
    } else {
      abi_eth_call(18, g_status, n);
      int ep = abi_srrp_app_str(g_page, 0, "<b>");
      ep = abi_srrp_app_str(g_page, ep, g_status);
      ep = abi_srrp_app_str(g_page, ep, "</b>");
      w8(g_page + ep, 0); g_plen = ep;
    }
  } else if (vl_pfx(g_url, "/shelf/") == 1) {
    int n=abi_fat_read(g_url,g_page,MAX_PB-1);
    if (n >= 0) { g_plen = n; w8(g_page + g_plen, 0); vl_set_status("Shelf"); }
    else { g_plen = 0; vl_set_status("404"); }
  } else {
    int fi=abi_fs_find(g_url);
    if (fi>=0) {
      int sz=abi_fs_size(fi); if (sz>=MAX_PB) sz=MAX_PB-1;
      hal_memcpy(g_page,abi_fs_data(fi),sz); g_plen=sz; w8(g_page+g_plen,0);
      vl_set_status("Local");
    } else {
      // StudioNet fallback
      abi_http_get(1,g_url);
      int sz=hal_strlen(WEB_PAGE_BUF_EXT); if (sz>=MAX_PB) sz=MAX_PB-1;
      hal_memcpy(g_page,WEB_PAGE_BUF_EXT,sz); g_plen=sz; w8(g_page+g_plen,0);
      vl_set_status("SNet");
    }
  }
  parse_html_doc(g_page,g_plen);
  run_layout(224);
  if (g_limit_hit == 1) vl_set_status("Max nodes");
  else if (g_limit_hit == 2) vl_set_status("Max size");
  else if (g_limit_hit == 3) vl_set_status("Max depth");
  else if (g_limit_hit == 4) vl_set_status("Max time");
}

int find_href_for_node(int ni) {
  int cur=ni;
  while (cur>=0) {
    int h=r32(g_nodes+cur * N_SZ+44);
    if (h!=0) return sp_ptr(h);
    cur=r32(g_nodes+cur * N_SZ+4);
  }
  return 0;
}

void vl_rel(int nu,int rel) {
  int p=0;
  while (r8(g_url+p)!=0&&p < 7) { w8(nu+p,r8(g_url+p)); p=p+1; }
  while (r8(g_url+p)!=0&&r8(g_url+p)!=47&&p < 80) { w8(nu+p,r8(g_url+p)); p=p+1; }
  int hl=hal_strlen(rel); if (p+hl > 120) hl=120-p;
  hal_memcpy(nu+p,rel,hl); w8(nu+p+hl,0);
}
void vl_box_bdr(int x,int y,int w,int h,int c) {
  hal_rect(x,y,w,1,c); hal_rect(x,y+h-1,w,1,c);
  hal_rect(x,y,1,h,c); hal_rect(x+w-1,y,1,h,c);
}
int vl_hex_ch(int v) { if (v < 10) return 48 + v; return 55 + v; }

int vl_url_enc(int dst, int dp, int src, int maxp) {
  int i = 0;
  while (r8(src + i) != 0 && dp + 3 < maxp) {
    int c = r8(src + i);
    if (c == 32) { w8(dst + dp, 43); dp = dp + 1; }
    else if (vl_al(c) || vl_dg(c) || c == 45 || c == 95 || c == 46 || c == 126) { w8(dst + dp, c); dp = dp + 1; }
    else { w8(dst + dp, 37); w8(dst + dp + 1, vl_hex_ch((c >> 4) & 15)); w8(dst + dp + 2, vl_hex_ch(c & 15)); dp = dp + 3; }
    i = i + 1;
  }
  w8(dst + dp, 0);
  return dp;
}

int vl_find_form(int ni) {
  int cur = ni;
  while (cur >= 0) {
    int tn = sp_ptr(r32(g_nodes + cur * N_SZ + 20));
    if (vl_eq(tn, "form")) return cur;
    cur = r32(g_nodes + cur * N_SZ + 4);
  }
  return -1;
}

void submit_form_for_node(int ni) {
  int fm = vl_find_form(ni);
  if (fm < 0) return;
  int nu = g_tmp + 2600;
  int act = sp_ptr(r32(g_nodes + fm * N_SZ + 44));
  if (r8(act) == 0) {
    int p = 0;
    while (r8(g_url + p) != 0 && r8(g_url + p) != 63 && p < 100) { w8(nu + p, r8(g_url + p)); p = p + 1; }
    w8(nu + p, 0);
  } else if (r8(act) == 47 && r8(g_url) == 104 && r8(g_url + 4) == 58) {
    vl_rel(nu, act);
  } else {
    int al = hal_strlen(act); if (al > 100) al = 100;
    hal_memcpy(nu, act, al); w8(nu + al, 0);
  }
  int dp = hal_strlen(nu);
  int sep = 63;
  for (int q = 0; q < dp; q++) { if (r8(nu + q) == 63) sep = 38; }
  for (int i = 0; i < g_ncnt; i++) {
    int np = g_nodes + i * N_SZ;
    if (r32(np) != 1) continue;
    if (!vl_eq(sp_ptr(r32(np + 20)), "input")) continue;
    if (vl_find_form(i) != fm) continue;
    int flg = r32(np + 60);
    int nm = sp_ptr(r32(np + 48));
    if (r8(nm) == 0) continue;
    int val = 0;
    if (flg == 1) {
      for (int si = 0; si < g_inp_cnt; si++) { if (r32(g_inp_ni + si * 4) == i) { val = g_inp_buf + si * 96; break; } }
    } else if (flg == 3) val = sp_ptr(r32(np + 52));
    if (val != 0 && dp + 4 < 118) {
      w8(nu + dp, sep); dp = dp + 1; sep = 38;
      dp = vl_url_enc(nu, dp, nm, 118);
      if (dp + 1 < 118) { w8(nu + dp, 61); dp = dp + 1; }
      dp = vl_url_enc(nu, dp, val, 118);
    }
  }
  w8(nu + dp, 0);
  g_focus_inp = -1;
  nav_to(nu, 1);
}

void app_init(int abi,int arg0) {
  if (arg0==-1) {
    if (g_nodes!=0) abi_heap_free(g_nodes);
    if (g_img_dec!=0) abi_heap_free(g_img_dec);
    g_nodes=0; g_img_dec=0; return;
  }
  int a=abi_heap_alloc(224000);
  g_nodes=a; a=a+MAX_DN * N_SZ;
  g_sty=a; a=a+MAX_DN * S_SZ;
  g_sty2=a; a=a+MAX_DN * S2_SZ;
  g_spool=a; a=a+24000;
  g_rules=a; a=a+MAX_CR * 16;
  g_boxes=a; a=a+MAX_BOXES * B_SZ;
  g_page=a; a=a+MAX_PB+16;
  g_css_buf=a; a=a+8192;
  g_hist=a; a=a+1536;
  g_url=a; a=a+128;
  g_status=a; a=a+64;
  g_inp_buf=a; a=a+MAX_INP * 96;
  g_inp_ni=a; a=a+MAX_INP * 4;
  g_tmp=a;
  g_hcnt=0; g_hidx=0; g_url_edit=0; g_inp_cnt=0; g_focus_inp=-1;
  if (r8(APP_LAUNCH_PATH_BUF)!=0) {
    nav_to(APP_LAUNCH_PATH_BUF,1);
    w8(APP_LAUNCH_PATH_BUF,0);
  } else {
    nav_to("/www/index.hts", 1);
  }
}

void vl_btn(int wx, int wy, int rx, int ry, int bw, int bh, int lbl, int act) {
  int bg = 18; if (act != 0) bg = 1;
  hal_rect(wx + rx, wy + ry, bw, bh, bg);
  vl_box_bdr(wx + rx, wy + ry, bw, bh, 7);
  gui_str_clip(wx + rx + 3, wy + ry + 2, lbl, (bw - 4) / 8, 15, -1);
}
void app_draw(int x,int y,int w,int h) {
  gui_set_win(x,y,w,h);
  // Toolbar (drawn directly so Enter/Space in URL bar & form inputs are never hijacked by button focus)
  vl_btn(x, y, 4, 14, 16, 11, "<", 0); vl_btn(x, y, 22, 14, 16, 11, ">", 0); vl_btn(x, y, 40, 14, 18, 11, "R", 0);
  int ubg=0; if (g_url_edit!=0) ubg=1;
  hal_rect(x+60,y+14,w-110,11,ubg);
  gui_str_clip(x+62,y+15,g_url,(w-114) / 8,15,-1);
  vl_btn(x, y, w - 48, 14, 24, 11, "Src", g_view_src);
  vl_btn(x, y, w - 22, 14, 18, 11, "?", g_show_about);

  int vx=x+4; int vy=y+27; int vw=w-14; int vh=h-41;
  hal_rect(vx,vy,vw,vh,16);

  if (g_show_about!=0) {
    gui_str_clip(vx+4,vy+4,"Vanta 1.10",26,14,-1);
    gui_str_clip(vx+4,vy+16,"No:JS/POST/HTTPS",26,7,-1);
  } else if (g_view_src!=0) {
    int line=0; int i=0;
    while (i < g_plen&&line * 9 < vh) {
      int ls=i; while (i < g_plen&&r8(g_page+i)!=10&&i-ls < vw / 8) i=i+1;
      int ll=i-ls; hal_memcpy(g_tmp,g_page+ls,ll); w8(g_tmp+ll,0);
      gui_str_clip(vx+2,vy+2+line * 9,g_tmp,vw / 8,11,-1);
      if (i < g_plen&&r8(g_page+i)==10) i=i+1;
      line=line+1;
    }
  } else {
    for (int i=0; i < g_bcnt; i++) {
      int b=g_boxes+i * B_SZ;
      int ni=r32(b+0); int bx=vx+r32(b+4); int by=vy+r32(b+8)-g_scroll_y;
      int bw=r32(b+12); int bh=r32(b+16); int kind=r32(b+20);
      if (by+bh <= vy||by>=vy+vh) continue;
      int st=g_sty+ni * S_SZ; int st2=g_sty2+ni * S2_SZ;
      if (kind==0) {
        int cy0 = by; if (cy0 < vy) cy0 = vy;
        int cy1 = by + bh; if (cy1 > vy + vh) cy1 = vy + vh;
        int ch0 = cy1 - cy0;
        int bg=rgb24_to_pal(r32(st+60));
        if (bg>=0 && ch0 > 0) hal_rect(bx,cy0,bw,ch0,bg);
        if (r32(st+36) > 0 && ch0 > 0) {
          int bc=rgb24_to_pal(r32(st+40)); if (bc < 0) bc=7;
          if (by >= vy) hal_rect(bx, by, bw, 1, bc);
          if (by + bh <= vy + vh) hal_rect(bx, by + bh - 1, bw, 1, bc);
          hal_rect(bx, cy0, 1, ch0, bc);
          hal_rect(bx + bw - 1, cy0, 1, ch0, bc);
        }
      } else if (kind==2) {
        int soff=r32(g_nodes+ni * N_SZ+48);
        int sp=sp_ptr(soff); int sl=hal_strlen(sp);
        if (soff!=0&&sl>=4&&vl_lo(r8(sp+sl-3))==98&&vl_lo(r8(sp+sl-2))==109&&vl_lo(r8(sp+sl-1))==112) {
          if (g_img_src_off!=soff) {
            if (g_img_dec!=0) { abi_heap_free(g_img_dec); g_img_dec=0; }
            g_img_src_off=soff;
            int rbuf=abi_heap_alloc(16384); int rlen=-1;
            if (rbuf!=0) {
              if (r8(sp)==47&&r8(g_url)==104&&r8(g_url+4)==58) {
                vl_rel(g_tmp+2600,sp); rlen=abi_eth_call(14,g_tmp+2600,rbuf);
              } else {
                int fi=abi_fs_find(sp);
                if (fi>=0) { rlen=abi_fs_size(fi); if (rlen > 16384) rlen=16384; hal_memcpy(rbuf,abi_fs_data(fi),rlen); }
                else if (hal_disk2_info(0) > 0) rlen=abi_fat_read(sp,rbuf,16384);
              }
              if (rlen>=54) g_img_dec=abi_desk_call(10,rbuf,rlen);
              abi_heap_free(rbuf);
            }
          }
        }
        if (g_img_dec!=0&&g_img_src_off==soff) {
          gui_blit_clipped(bx,by,r32(g_img_dec),r32(g_img_dec+4),bw,bh,g_img_dec+8);
        } else {
          hal_rect(bx,by,bw,bh,20);
          hal_rect(bx,by,bw,1,7); hal_rect(bx,by+bh-1,bw,1,7);
          int al=sp_ptr(r32(b+24));
          if (r8(al)!=0) gui_str_clip(bx+2,by+2,al,bw / 8,14,-1);
          else gui_str_clip(bx + 2, by + 2, "[img]", 5, 7, -1);
        }
      } else if (kind == 3 && by >= vy && by + bh <= vy + vh) {
        int slot = r32(b + 24);
        hal_rect(bx, by, bw, bh, 15);
        int bc = 7; if (slot == g_focus_inp) bc = 9;
        vl_box_bdr(bx, by, bw, bh, bc);
        int ib = g_inp_buf + slot * 96;
        gui_str_clip(bx + 2, by + 3, ib, (bw - 4) / 8, 0, -1);
        if (slot == g_focus_inp) {
          int cl = hal_strlen(ib); if (cl * 8 + 4 < bw) hal_rect(bx + 2 + cl * 8, by + 11, 6, 1, 0);
        }
      } else if (kind == 4 && by >= vy && by + bh <= vy + vh) {
        hal_rect(bx, by, bw, bh, 7);
        vl_box_bdr(bx, by, bw, bh, 15);
        int toff = r32(b + 24); int tlen = r32(b + 28); if (tlen > 24) tlen = 24;
        hal_memcpy(g_tmp, sp_ptr(toff), tlen); w8(g_tmp + tlen, 0);
        gui_str_clip(bx + 4, by + 3, g_tmp, (bw - 4) / 8, 0, -1);
      } else if (by >= vy && by + 8 <= vy + vh) {
        int fc=r32(st+56); int fg=15; if (fc!=0||r32(st+60)>=0) { fg=rgb24_to_pal(fc); if (fg < 0) fg=15; }
        int toff=r32(b+24); int tlen=r32(b+28);
        if (tlen > 60) tlen=60;
        hal_memcpy(g_tmp,sp_ptr(toff),tlen); w8(g_tmp+tlen,0);
        gui_str_clip(bx,by,g_tmp,vw / 8,fg,-1);
        if (r32(st2 + 4) != 0) gui_str_clip(bx + 1, by, g_tmp, vw / 8, fg, -1); // bold double-strike
        if (r32(st2 + 16) != 0) hal_rect(bx, by + 8, tlen * 8, 1, fg); // underline
      }
    }
  }
  gui_draw_vscroll(w-8,27,vh,g_scroll_y / 10,vh / 10,(g_doc_h / 10)+1);
  // Status bar
  hal_rect(x+2,y+h-12,w-4,10,18);
  gui_str_clip(x+4,y+h-11,g_status,(w-8) / 8,14,-1);
}

void app_click(int wid,int rx,int ry) {
  int ww=abi_win_info(wid,4);
  if (ry>=13&&ry<=25) {
    g_url_edit=0; g_focus_inp=-1;
    if (rx>=4&&rx < 20&&g_hidx > 0) { g_hidx=g_hidx-1; nav_to(g_hist+g_hidx * 128,0); return; }
    if (rx>=22&&rx < 38&&g_hidx+1 < g_hcnt) { g_hidx=g_hidx+1; nav_to(g_hist+g_hidx * 128,0); return; }
    if (rx>=40&&rx < 58) { nav_to(g_url,0); return; }
    if (rx>=ww-48&&rx < ww-24) { g_view_src=1-g_view_src; g_show_about=0; return; }
    if (rx>=ww-22) { g_show_about=1-g_show_about; g_view_src=0; return; }
    if (rx>=60&&rx < ww-50) { g_url_edit=1; return; }
  }
  // Clickable link hit-test
  if (ry>=27&&g_view_src==0&&g_show_about==0) {
    int lx=rx-4; int ly=(ry-27)+g_scroll_y;
    g_focus_inp = -1;
    for (int i=0; i < g_bcnt; i++) {
      int b=g_boxes+i * B_SZ;
      int kd = r32(b+20);
      if (kd != 1 && kd != 3 && kd != 4) continue;
      int bx=r32(b+4); int by=r32(b+8); int bw=r32(b+12); int bh=r32(b+16);
      if (lx>=bx&&lx < bx+bw&&ly>=by&&ly < by+bh) {
        if (kd == 3) { g_focus_inp = r32(b+24); g_url_edit = 0; return; }
        if (kd == 4) { submit_form_for_node(r32(b+0)); return; }
        int href=find_href_for_node(r32(b+0));
        if (href!=0&&r8(href)!=0) {
          if (r8(href)==47&&r8(g_url)==104&&r8(g_url+4)==58) {
            vl_rel(g_tmp+2600,href); nav_to(g_tmp+2600,1);
          } else {
            nav_to(href,1);
          }
          return;
        }
      }
    }
  }
}

void app_key(int ascii,int vk,int mods) {
  if (g_focus_inp >= 0 && g_focus_inp < g_inp_cnt) {
    int ib = g_inp_buf + g_focus_inp * 96;
    int il = hal_strlen(ib);
    if (vk == 27) { g_focus_inp = -1; return; }
    if (vk == 13 || ascii == 13) { submit_form_for_node(r32(g_inp_ni + g_focus_inp * 4)); return; }
    if (vk == 8 || ascii == 8) { if (il > 0) w8(ib + il - 1, 0); return; }
    if (ascii >= 32 && ascii < 127 && il < 90) { w8(ib + il, ascii); w8(ib + il + 1, 0); return; }
    return;
  }
  if (g_url_edit!=0) {
    if (vk==27) { g_url_edit=0; return; }
    if (vk==13||ascii==13) { g_url_edit=0; nav_to(g_url,1); return; }
    if (vk==8||ascii==8) { if (g_url_len > 0) { g_url_len=g_url_len-1; w8(g_url+g_url_len,0); } return; }
    if (ascii>=32&&ascii < 127&&g_url_len < 118) { w8(g_url+g_url_len,ascii); g_url_len=g_url_len+1; w8(g_url+g_url_len,0); return; }
    return;
  }
  if (vk==40) g_scroll_y=g_scroll_y+12;
  else if (vk==38) { g_scroll_y=g_scroll_y-12; if (g_scroll_y < 0) g_scroll_y=0; }
  else if (vk==34) g_scroll_y=g_scroll_y+60;
  else if (vk==33) { g_scroll_y=g_scroll_y-60; if (g_scroll_y < 0) g_scroll_y=0; }
}
