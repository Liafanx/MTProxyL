// Independent HUD add-on. Build the patch with the installed game's palette.
function mekoFaces(iwad) {
  const view = new DataView(iwad.buffer, iwad.byteOffset, iwad.length);
  const read = offset => view.getUint32(offset, true);
  let palette;
  for (let i = 0, pos = read(8); i < read(4); i++, pos += 16) {
    if (String.fromCharCode(...iwad.slice(pos + 8, pos + 15)) === 'PLAYPAL') {
      palette = iwad.subarray(read(pos), read(pos) + 768);
      break;
    }
  }
  if (!palette) throw new Error('В пакете нет палитры');
  const match = rgb => {
    let best = Infinity, color;
    for (let j = 0; j < 256; j++) {
      const d = rgb.reduce((s, v, k) => s + (v - palette[3*j+k]) ** 2, 0);
      if (d < best) { best = d; color = j; }
    }
    return color;
  };
  const [ink,fur,blue,grey,white,pink,green,lime,red,gold,navy] = [
    [6,4,9],[26,25,32],[50,52,68],[107,110,120],[255,245,219],[233,121,125],
    [135,194,41],[204,255,86],[235,45,20],[255,187,53],[22,52,132]
  ].map(match);
  const faces = [];
  function draw(name, damage, look = 0, mood = '') {
    const w = 30, h = 30, stride = h+5, start = 8+4*w;
    const patch = new Uint8Array(start+w*stride);
    const buf = new DataView(patch.buffer);
    [w,h,-2,-1].forEach((v,i) => buf.setInt16(i*2,v,true));
    for (let x=0; x<w; x++) {
      const p = start+x*stride;
      buf.setUint32(8+4*x,p,true);
      patch[p+1] = h;
      patch[p+4+h] = 255;
    }
    const box = (x,y,a,b,c) => {
      for (let i=x; i<x+a; i++) patch.fill(c,start+i*stride+3+y,start+i*stride+3+y+b);
    };
    const dot = (x,y,c) => box(x,y,1,1,c);
    const dead = mood === 'dead', god = mood === 'god', hit = mood === 'hit';
    const rim = god ? lime : hit ? red : gold;
    box(0,0,w,h,hit ? red : navy);
    for (let y=0; y<30; y++) {
      const edge = y<6 ? 2 : y<11 ? 3 : y<21 ? 1 : Math.min(9,2+(y-21));
      box(edge,y,w-edge*2,1,ink);
      box(edge+1,y,w-edge*2-2,1,fur);
    }
    for (let y=0;y<8;y++) {
      box(4+y,y,22-2*y,1,hit ? red : navy);
      for (let x of [3+y,26-y]) dot(x,y,rim);
      if (y>1) for (let x of [4,26-y]) box(x,y,y-1,1,y<5 ? pink : blue);
    }
    box(11,7,9,1,blue);
    box(12,8,2,2,blue);
    for (let left of [true,false]) {
      const x = left ? 4 : 17;
      box(x-1,12,11,8,ink);
      if (dead) {
        for(let i=0;i<6;i++) { dot(x+1+i,13+i,white); dot(x+6-i,13+i,white); }
      } else {
        const eye = god ? gold : mood === 'anger' ? red : hit ? white : lime;
        box(x,13,9,5,eye);
        box(x+1,18,6,1,eye);
        box(x,13,9,1,god ? white : green);
        box(x+3+look,13,3,6,ink);
        dot(x+3+look,14,white);
        const slant = (mood === 'anger' || mood === 'grin' ? 3 : 1) + Math.floor(damage/2);
        for(let i=0; i<9; i++) {
          const n = Math.floor((left ? i : 8)*slant/9) - (left ? 0 : Math.floor(i*slant/9));
          box(x+i,12,1,n+1,ink);
        }
      }
      for(let i=0; i<7; i++) {
        const px = left ? i : 29-i;
        dot(px,21,grey);
        dot(px,24-Math.floor(i/3),white);
        dot(left ? i+2 : 27-i,29-Math.floor(i/2),gold);
      }
    }
    box(13,20,4,1,pink);
    box(14,21,2,1,pink);
    box(14,22,2,2,ink);
    box(11,23,8,1,ink);
    if (mood === 'grin') { box(10,23,10,2,white); dot(10,22,white); dot(19,22,white); }
    if (hit || mood === 'anger') { box(12,23,6,3,ink); box(13,25,4,1,red); dot(12,23,white); dot(17,23,white); }
    for(let i=0;i<damage;i++) box(22-i,8+i,2,1,red);
    if (damage>2) box(7,19,2,damage,red);
    box(9,28,12,2,navy);
    for(let i of [10,14,18]) box(i,28,2,2,gold);
    faces.push({name,patch});
  }
  for (let d=0; d<5; d++) {
    [0,-1,1].forEach((x,i) => draw('STFST'+d+i,d,x));
    draw('STFTR'+d+'0',d,2);
    draw('STFTL'+d+'0',d,-2);
    draw('STFOUCH'+d,d,0,'hit');
    draw('STFEVL'+d,d,0,'grin');
    draw('STFKILL'+d,d,0,'anger');
  }
  draw('STFGOD0',0,0,'god');
  draw('STFDEAD0',4,0,'dead');
  const directory = 12 + faces.reduce((n,f) => n + f.patch.length,0);
  const mod = new Uint8Array(directory + faces.length*16);
  const write = (p,v) => new DataView(mod.buffer).setUint32(p,v,true);
  mod.set([80,87,65,68]);
  write(4,faces.length);
  write(8,directory);
  let offset = 12;
  faces.forEach(({name,patch},i) => {
    const pos = directory + i*16;
    write(pos,offset);
    write(pos+4,patch.length);
    mod.set(new TextEncoder().encode(name),pos+8);
    mod.set(patch,offset);
    offset += patch.length;
  });
  return mod;
}
