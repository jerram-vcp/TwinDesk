"""Run real H.264 samples through the receiver parser and check frame contents."""
import subprocess as sp, tempfile, re, struct, pathlib, os
os.chdir(pathlib.Path(__file__).resolve().parent)
with tempfile.TemporaryDirectory() as tmp:
    c = pathlib.Path(tmp)/'parse.c'
    c.write_text(r'''
#include "AnnexB.h"
#include "Wire.h"
#include <stdio.h>
#include <stdlib.h>
#include <assert.h>
int main(void) {
    uint8_t h[5];
    while (fread(h,1,5,stdin)==5) {
        uint32_t n = TDLength(h);
        assert(n);
        uint8_t *src=malloc(n), *dst=malloc(n);
        assert(fread(src,1,n,stdin)==n);
        ParsedFrame f;
        if (!h[0]) { free(dst); dst=src; }
        assert(convertFrame(src,n,h[0],dst,&f));
        for (int i=0;i<2;i++) if(f.parameterLengths[i]){
            fwrite("\0\0\0\1",1,4,stdout);
            fwrite(f.parameters[i],1,f.parameterLengths[i],stdout);
        }
        size_t p=0;
        while (p<f.bytesWritten){
            assert(p+4<=f.bytesWritten);
            uint8_t *v=dst+p;
            uint32_t len=((uint32_t)v[0]<<24)|v[1]<<16|v[2]<<8|v[3];
            assert(len && p+4+len<=f.bytesWritten);
            fwrite("\0\0\0\1",1,4,stdout);
            fwrite(v+4,1,len,stdout);
            p+=4+len;
        }
        if (dst!=src) free(dst);
        free(src);
    }
}
''')
    prog = tmp+'/parse'
    sp.check_call(['cc','-I../Receiver','-I../Common','-O2',str(c),'-o',prog])
    ff=['ffmpeg','-v','error','-nostdin']
    def decoded(raw):
        return sp.check_output(ff+['-f','h264','-i','pipe:0','-f','md5','-'],input=raw)
    for source,mode in [('testsrc2','2560x1440:rate=30'),('smptebars','2560x1440:rate=30'),('testsrc2','1920x1080:rate=60'),('testsrc2','2560x1440:rate=60')]:
        raw=sp.check_output(ff+['-f','lavfi','-i',source+'=size='+mode,'-frames:v','15',
            '-pix_fmt','yuv420p','-c:v','libx264','-preset','ultrafast','-tune','zerolatency',
            '-x264-params','keyint=7:aud=1:repeat-headers=1','-f','h264','-'])
        frames=[]
        for nal in re.split(b'\x00\x00\x00?\x01',raw):
            if not nal: continue
            if nal[0]&31==9: frames.append([])
            else: frames[-1].append(nal)
        assert len(frames)==15
        stream=bytearray()
        for units in frames:
            key=any(n[0]&31==5 for n in units)
            body=b''.join(b'\0\0\0\1'+n for n in units)
            stream.extend(struct.pack('>BI',key,len(body))+body)
        result=sp.check_output([prog],input=stream)
        assert decoded(raw)==decoded(result)
        print(source,mode,'decoded checksum matched across 15 frames')
