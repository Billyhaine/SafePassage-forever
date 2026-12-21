"""Minimal read-only reader for a local WoW CASC install (Python stdlib only).

Supports: local .idx v7 indices, data.NNN archives, BLTE (N/Z/F frames; encrypted E frames
are skipped), the ENCODING file, and MFST root files (v1 and v2). Enough to read files by
FileDataID. Read-only: it never writes into the game folder.
"""
import os, struct, zlib, glob, bisect

def _hex(b):
    return b.hex()

class CASC:
    def __init__(self, wow_dir, build_key, product_dirs=("data",)):
        self.wow = wow_dir
        self.data_dir = os.path.join(wow_dir, "Data", "data")
        self.build = self._read_config(build_key)
        self.index = {}
        for d in product_dirs:
            self._load_indices(os.path.join(wow_dir, "Data", d))
        enc_ckey, enc_ekey = self.build["encoding"].split()
        self._load_encoding(bytes.fromhex(enc_ekey))
        self.root_ckey = bytes.fromhex(self.build["root"].split()[0])

    # ---------------------------------------------------------------- config
    def _read_config(self, key):
        p = os.path.join(self.wow, "Data", "config", key[0:2], key[2:4], key)
        cfg = {}
        with open(p, "r", encoding="utf-8") as f:
            for line in f:
                if "=" in line and not line.startswith("#"):
                    k, v = line.split("=", 1)
                    cfg[k.strip()] = v.strip()
        return cfg

    # ---------------------------------------------------------------- indices
    def _load_indices(self, d):
        files = glob.glob(os.path.join(d, "*.idx"))
        latest = {}
        for f in files:
            name = os.path.basename(f)
            bucket, ver = int(name[0:2], 16), int(name[2:10], 16)
            if bucket not in latest or ver > latest[bucket][0]:
                latest[bucket] = (ver, f)
        for _, f in latest.values():
            with open(f, "rb") as fh:
                raw = fh.read()
            h2len = struct.unpack_from("<I", raw, 0)[0]
            pos = (8 + h2len + 0x0F) & ~0x0F
            data_len = struct.unpack_from("<I", raw, pos)[0]
            pos += 8
            for i in range(data_len // 18):
                e = pos + i * 18
                key = raw[e:e + 9]
                hi = raw[e + 9]
                lo = struct.unpack_from(">I", raw, e + 10)[0]
                size = struct.unpack_from("<I", raw, e + 14)[0]
                archive = (hi << 2) | ((lo & 0xC0000000) >> 30)
                offset = lo & 0x3FFFFFFF
                if key not in self.index:
                    self.index[key] = (archive, offset, size)

    # ---------------------------------------------------------------- raw read
    def read_ekey(self, ekey):
        loc = self.index.get(ekey[:9])
        if loc is None:
            raise KeyError("ekey not in local storage: " + _hex(ekey))
        archive, offset, size = loc
        with open(os.path.join(self.data_dir, "data.%03d" % archive), "rb") as fh:
            fh.seek(offset + 30)          # skip the 30-byte local header
            blob = fh.read(size - 30)
        return blte_decode(blob)

    # ---------------------------------------------------------------- encoding
    def _load_encoding(self, ekey):
        raw = self.read_ekey(ekey)
        assert raw[:2] == b"EN", "bad encoding magic"
        ckey_size, ekey_size = raw[3], raw[4]
        ce_page_kb, es_page_kb = struct.unpack_from(">HH", raw, 5)
        ce_pages, es_pages = struct.unpack_from(">II", raw, 9)
        espec_size = struct.unpack_from(">I", raw, 18)[0]
        pos = 22 + espec_size
        self._ce_first = []
        for i in range(ce_pages):
            self._ce_first.append(raw[pos:pos + ckey_size])
            pos += ckey_size + 16
        self._ce_pages_start = pos
        self._ce_page_size = ce_page_kb * 1024
        self._ckey_size, self._ekey_size = ckey_size, ekey_size
        self._enc = raw

    def ckey_to_ekey(self, ckey):
        i = bisect.bisect_right(self._ce_first, ckey) - 1
        if i < 0:
            return None
        raw, cs, es = self._enc, self._ckey_size, self._ekey_size
        pos = self._ce_pages_start + i * self._ce_page_size
        end = pos + self._ce_page_size
        while pos < end:
            count = raw[pos]
            if count == 0:
                break
            key = raw[pos + 6:pos + 6 + cs]
            if key == ckey:
                return raw[pos + 6 + cs:pos + 6 + cs + es]
            pos += 6 + cs + es * count
        return None

    def read_ckey(self, ckey):
        ekey = self.ckey_to_ekey(ckey)
        if ekey is None:
            raise KeyError("ckey not in encoding: " + _hex(ckey))
        return self.read_ekey(ekey)

    # ---------------------------------------------------------------- root
    def scan_root(self, wanted=None, locale_mask=0x2):
        """Return {fdid: ckey}. If `wanted` is a set, only those FileDataIDs are kept."""
        raw = self.read_ckey(self.root_ckey)
        out = {}
        pos = 0
        version = 1
        if raw[:4] == b"TSFM":
            header_size, ver = struct.unpack_from("<II", raw, 4)
            if header_size == 0x18:
                version = ver
                pos = 0x18
            else:
                pos = 12   # old MFST: magic, total, named
        else:
            raise ValueError("unsupported (pre-MFST) root")
        n = len(raw)
        while pos < n:
            count = struct.unpack_from("<I", raw, pos)[0]
            if version >= 2:
                locale, u1, u2 = struct.unpack_from("<III", raw, pos + 4)
                u3 = raw[pos + 16]
                content = u1 | u2 | (u3 << 17)
                pos += 17
            else:
                content, locale = struct.unpack_from("<II", raw, pos + 4)
                pos += 12
            deltas = struct.unpack_from("<%di" % count, raw, pos)
            pos += 4 * count
            ckeys_pos = pos
            pos += 16 * count
            if not (content & 0x10000000):
                pos += 8 * count
            use = (locale & locale_mask) or locale == 0xFFFFFFFF or locale == 0
            if not use:
                continue
            fid = -1
            for i, d in enumerate(deltas):
                fid = fid + 1 + d
                if wanted is None or fid in wanted:
                    if fid not in out:
                        out[fid] = raw[ckeys_pos + 16 * i: ckeys_pos + 16 * i + 16]
        return out


def blte_decode(blob):
    if blob[:4] != b"BLTE":
        raise ValueError("not BLTE")
    header_size = struct.unpack_from(">I", blob, 4)[0]
    if header_size == 0:
        return _blte_frame(blob[8:])
    count = struct.unpack_from(">I", blob, 8)[0] & 0x00FFFFFF
    pos = 12
    frames = []
    for _ in range(count):
        csize, dsize = struct.unpack_from(">II", blob, pos)
        frames.append(csize)
        pos += 24
    out = []
    pos = header_size
    for csize in frames:
        out.append(_blte_frame(blob[pos:pos + csize]))
        pos += csize
    return b"".join(out)


def _blte_frame(fr):
    mode = fr[:1]
    if mode == b"N":
        return fr[1:]
    if mode == b"Z":
        return zlib.decompress(fr[1:])
    if mode == b"F":
        return blte_decode(fr[1:])
    if mode == b"E":
        raise ValueError("encrypted frame")
    raise ValueError("unknown BLTE mode %r" % mode)


def iter_chunks(data):
    pos = 0
    while pos + 8 <= len(data):
        tag = data[pos:pos + 4][::-1]
        size = struct.unpack_from("<I", data, pos + 4)[0]
        yield tag, data[pos + 8:pos + 8 + size]
        pos += 8 + size


def wdt_minimaps(wdt_bytes):
    """Return {(x, y): minimap FileDataID} from a WDT's MAID chunk."""
    out = {}
    for tag, body in iter_chunks(wdt_bytes):
        if tag == b"MAID":
            stride = len(body) // 4096
            for i in range(4096):
                vals = struct.unpack_from("<%dI" % (stride // 4), body, i * stride)
                mm = vals[7] if len(vals) > 7 else 0   # 8th field: minimap texture
                if mm:
                    out[(i % 64, i // 64)] = mm
    return out
