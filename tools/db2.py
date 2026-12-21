"""Minimal WDC5 (DB2) reader for fixed-size-record tables. Returns rows as dicts:
{"id": int, "rel": int or None, "f": [field values...]}  (array fields come back as lists).
Encrypted sections are skipped.
"""
import struct

def _bits(data, bit_off, nbits):
    byte = bit_off >> 3
    chunk = int.from_bytes(data[byte:byte + ((bit_off & 7) + nbits + 7) // 8 + 1], "little")
    return (chunk >> (bit_off & 7)) & ((1 << nbits) - 1)

def read_wdc5(raw):
    assert raw[:4] == b"WDC5", raw[:4]
    p = 4 + 4 + 128
    (rec_count, field_count, rec_size, str_size, table_hash, layout_hash, min_id, max_id, locale) = struct.unpack_from("<9I", raw, p); p += 36
    flags, id_index = struct.unpack_from("<HH", raw, p); p += 4
    (total_fields, bitpacked_off, lookup_cols, fsi_size, common_size, pallet_size, section_count) = struct.unpack_from("<7I", raw, p); p += 28
    sections = []
    for _ in range(section_count):
        sections.append(struct.unpack_from("<Q8I", raw, p)); p += 40
    p += 4 * total_fields                    # field_structure (size, position)
    fsi = []
    for _ in range(fsi_size // 24):
        fsi.append(struct.unpack_from("<HHIIIII", raw, p)); p += 24
    pallet = raw[p:p + pallet_size]; p += pallet_size
    common = raw[p:p + common_size]; p += common_size

    # Per-field offsets into pallet / common data.
    pal_off, com_off, po, co = [], [], 0, 0
    for (off_bits, size_bits, add_size, stype, v1, v2, v3) in fsi:
        pal_off.append(po); com_off.append(co)
        if stype in (3, 4): po += add_size
        elif stype == 2: co += add_size
    common_maps = []
    for i, (off_bits, size_bits, add_size, stype, v1, v2, v3) in enumerate(fsi):
        m = {}
        if stype == 2:
            for k in range(add_size // 8):
                rid, val = struct.unpack_from("<II", common, com_off[i] + 8 * k)
                m[rid] = val
        common_maps.append(m)

    rows = []
    if flags & 1:
        raise ValueError("offset-map (variable record) tables not supported")
    for (tact, file_off, s_rec, s_str, recs_end, idl_size, rel_size, om_count, copy_count) in sections:
        if s_rec == 0:
            continue
        q = file_off
        recs = raw[q:q + s_rec * rec_size]; q += s_rec * rec_size
        q += s_str
        ids = list(struct.unpack_from("<%dI" % (idl_size // 4), raw, q)) if idl_size else None; q += idl_size
        copies = [struct.unpack_from("<II", raw, q + 8 * k) for k in range(copy_count)]; q += 8 * copy_count
        q += 6 * om_count
        rel = {}
        if rel_size:
            n_rel = struct.unpack_from("<I", raw, q)[0]
            for k in range(n_rel):
                fid, idx = struct.unpack_from("<II", raw, q + 12 + 8 * k)
                rel[idx] = fid
        if tact and not any(recs[:64]):
            continue                         # encrypted and not decryptable
        sec_rows = []
        for r in range(s_rec):
            rec = recs[r * rec_size:(r + 1) * rec_size]
            vals = []
            for i, (off_bits, size_bits, add_size, stype, v1, v2, v3) in enumerate(fsi):
                if stype == 0:
                    nbytes = size_bits // 8; b = off_bits // 8
                    if nbytes > 4 and nbytes % 4 == 0:
                        vals.append(list(struct.unpack_from("<%di" % (nbytes // 4), rec, b)))
                    else:
                        vals.append(int.from_bytes(rec[b:b + nbytes], "little"))
                elif stype in (1, 5):
                    v = _bits(rec, off_bits, size_bits)
                    if stype == 5 and v & (1 << (size_bits - 1)):
                        v -= 1 << size_bits
                    vals.append(v)
                elif stype == 2:
                    vals.append(None)        # filled after the id is known
                elif stype == 3:
                    idx = _bits(rec, off_bits, size_bits)
                    vals.append(struct.unpack_from("<I", pallet, pal_off[i] + 4 * idx)[0])
                elif stype == 4:
                    idx = _bits(rec, off_bits, size_bits)
                    vals.append(list(struct.unpack_from("<%dI" % v3, pallet, pal_off[i] + 4 * idx * v3)))
                else:
                    vals.append(None)
            rid = ids[r] if ids else vals[id_index]
            for i, f in enumerate(fsi):
                if f[3] == 2:
                    vals[i] = common_maps[i].get(rid, f[4])
            sec_rows.append({"id": rid, "rel": rel.get(r), "f": vals})
        by_id = {row["id"]: row for row in sec_rows}
        for new_id, old_id in copies:
            if old_id in by_id:
                src = by_id[old_id]
                sec_rows.append({"id": new_id, "rel": src["rel"], "f": list(src["f"])})
        rows.extend(sec_rows)
    return rows

def s32(v):
    return v - (1 << 32) if isinstance(v, int) and v >= 1 << 31 else v
