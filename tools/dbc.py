import struct

# Loaded files kept by path and format: several passes read the same one (Spell.dbc, AreaTable.dbc)
_loaded = {}


def load(path, fmt):
    """fmt chars: i=int u=uint f=float s=string x=skip. Each row unpacked in one call; a file loaded once per format."""
    key = (path, fmt)
    if key not in _loaded:
        b = open(path, 'rb').read()
        magic, nrec, nfld, rsz, ssz = struct.unpack_from('<4s4i', b, 0)
        assert magic == b'WDBC'
        assert len(fmt) == nfld, (path, len(fmt), nfld)
        strs = b[20 + nrec * rsz:]
        row_struct = struct.Struct('<' + ''.join('f' if c == 'f' else 'I' if c == 'u' else 'i' for c in fmt))
        kept = [i for i, c in enumerate(fmt) if c != 'x']
        texts = [i for i, c in enumerate(fmt) if c == 's']
        rows = []
        for r in range(nrec):
            values = row_struct.unpack_from(b, 20 + r * rsz)
            if texts:
                values = list(values)
                for i in texts:
                    v = values[i]
                    values[i] = strs[v:strs.index(b'\0', v)].decode('utf8', 'replace')
            rows.append([values[i] for i in kept])
        _loaded[key] = rows
    # each caller gets its own lists, as before (some change their rows)
    return [list(r) for r in _loaded[key]]


def fields(path):
    b = open(path, 'rb').read()
    return struct.unpack_from('<4s4i', b, 0)
