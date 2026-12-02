import socket,time,sys
s=socket.socket(socket.AF_UNIX); s.connect('/tmp/q/mon.sock'); time.sleep(0.3)
def cmd(c):
    s.sendall((c+'\n').encode()); time.sleep(0.15)
    try: s.recv(65536)
    except: pass
s.settimeout(0.5)
m={' ':'spc','.':'dot','-':'minus','/':'slash','\n':'ret'}
for line in sys.argv[1:-1]:
    for ch in line+'\n':
        k=m.get(ch,ch)
        cmd('sendkey '+k)
    time.sleep(float(sys.argv[-1]))
cmd('screendump /tmp/q/shot.ppm'); time.sleep(1)
from PIL import Image; Image.open('/tmp/q/shot.ppm').save('/tmp/q/shot.png')
