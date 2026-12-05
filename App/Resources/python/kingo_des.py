#!/usr/bin/env python3
"""金智（KINGOSOFT）strEnc / strDec 的 Python 移植。

原算法来自 /wzzyjw/custom/js/jkingo.des.js，逐行对应：

    strEnc(data, firstKey, secondKey, thirdKey)
      · 每 4 个字符为一组
      · 每组 strToBt() 转成 64 位二进制串
      · 用密钥的每个 64 位块依次 enc()
      · bt64ToHex() 输出十六进制

    getKeyBytes(key)
      · 密钥也按 4 字符一组转成 64 位块

注意：输出是**十六进制字符串**，不是 base64。
SetKingoEncypt.jsp 里的 b64_encode 是把 strEnc 的结果再 base64。
"""


def str_to_bt(s: str):
    """字符串（最多4字符）→ 64 位二进制列表。"""
    leng = len(s)
    bt = [0] * 64
    for i in range(leng):
        k = ord(s[i])
        for j in range(16):
            pow_val = 1 << (15 - j)
            bt[i * 16 + j] = 1 if (k & pow_val) != 0 else 0
    return bt


def bt64_to_hex(byte_data):
    """64 位二进制列表 → 16 位十六进制。"""
    hex_str = ''
    for i in range(16):
        tmp = 0
        for j in range(4):
            tmp = tmp * 2 + byte_data[i * 4 + j]
        hex_str += format(tmp, 'X')
    return hex_str


def get_key_bytes(key: str):
    """密钥 → 64 位块列表。"""
    key_bytes = []
    leng = len(key)
    iterator = leng // 4
    remainder = leng % 4
    for i in range(iterator):
        key_bytes.append(str_to_bt(key[i * 4:i * 4 + 4]))
    if remainder > 0:
        key_bytes.append(str_to_bt(key[iterator * 4:]))
    return key_bytes


# ── DES 核心（标准 S 盒与置换表）────────────────────────────────
IP = [58, 50, 42, 34, 26, 18, 10, 2, 60, 52, 44, 36, 28, 20, 12, 4,
      62, 54, 46, 38, 30, 22, 14, 6, 64, 56, 48, 40, 32, 24, 16, 8,
      57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19, 11, 3,
      61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7]
IP_1 = [40, 8, 48, 16, 56, 24, 64, 32, 39, 7, 47, 15, 55, 23, 63, 31,
        38, 6, 46, 14, 54, 22, 62, 30, 37, 5, 45, 13, 53, 21, 61, 29,
        36, 4, 44, 12, 52, 20, 60, 28, 35, 3, 43, 11, 51, 19, 59, 27,
        34, 2, 42, 10, 50, 18, 58, 26, 33, 1, 41, 9, 49, 17, 57, 25]
E = [32, 1, 2, 3, 4, 5, 4, 5, 6, 7, 8, 9, 8, 9, 10, 11, 12, 13,
     12, 13, 14, 15, 16, 17, 16, 17, 18, 19, 20, 21, 20, 21, 22, 23, 24, 25,
     24, 25, 26, 27, 28, 29, 28, 29, 30, 31, 32, 1]
P = [16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10,
     2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25]
PC1 = [57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18,
       10, 2, 59, 51, 43, 35, 27, 19, 11, 3, 60, 52, 44, 36,
       63, 55, 47, 39, 31, 23, 15, 7, 62, 54, 46, 38, 30, 22,
       14, 6, 61, 53, 45, 37, 29, 21, 13, 5, 28, 20, 12, 4]
PC2 = [14, 17, 11, 24, 1, 5, 3, 28, 15, 6, 21, 10,
       23, 19, 12, 4, 26, 8, 16, 7, 27, 20, 13, 2,
       41, 52, 31, 37, 47, 55, 30, 40, 51, 45, 33, 48,
       44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32]
SHIFTS = [1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1]

SBOX = [
    # S1
    [14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7,
     0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8,
     4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0,
     15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13],
    # S2
    [15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10,
     3, 13, 4, 7, 15, 2, 8, 14, 12, 0, 1, 10, 6, 9, 11, 5,
     0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15,
     13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9],
    # S3
    [10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8,
     13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1,
     13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7,
     1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12],
    # S4
    [7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15,
     13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9,
     10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4,
     3, 15, 0, 6, 10, 1, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14],
    # S5
    [2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9,
     14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6,
     4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14,
     11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3],
    # S6
    [12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11,
     10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8,
     9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6,
     4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13],
    # S7
    [4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1,
     13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6,
     1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2,
     6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12],
    # S8
    [13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7,
     1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2,
     7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8,
     2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11],
]


def _permute(bits, table):
    return [bits[t - 1] for t in table]


def _sbox_sub(bits):
    out = []
    for i in range(8):
        chunk = bits[i * 6:(i + 1) * 6]
        row = chunk[0] * 2 + chunk[5]
        col = chunk[1] * 8 + chunk[2] * 4 + chunk[3] * 2 + chunk[4]
        v = SBOX[i][row * 16 + col]
        out += [(v >> 3) & 1, (v >> 2) & 1, (v >> 1) & 1, v & 1]
    return out


def _subkeys(key_bits):
    """对应 JS generateKeys() 的密钥扩展。

    注意：这里不是标准 DES 的 PC1！
    JS 里的重排是：
        for(i=0;i<7;i++){ for(j=0,k=7;j<8;j++,k--){ key[i*8+j]=keyByte[8*k+i]; } }
    即把 64 位按 (列=i, 行=k 逆序) 取出前 56 位，等价于一条自定义 PC1。
    之后才是 28+28 循环左移 + PC2。
    """
    # 自定义 PC1：key[i*8+j] = keyByte[8*(7-j) + i]，i<7, j<8
    key56 = [0] * 56
    for i in range(7):
        for j in range(8):
            k = 7 - j
            key56[i * 8 + j] = key_bits[8 * k + i]

    c, d = key56[:28], key56[28:]
    keys = []
    for sh in SHIFTS:
        c = c[sh:] + c[:sh]
        d = d[sh:] + d[:sh]
        keys.append(_permute(c + d, PC2))
    return keys


def enc(data_bits, key_bits):
    """金智的 enc()：标准 DES 单块加密。"""
    subkeys = _subkeys(key_bits)
    b = _permute(data_bits, IP)
    l, r = b[:32], b[32:]
    for i in range(16):
        er = _permute(r, E)
        x = [er[j] ^ subkeys[i][j] for j in range(48)]
        x = _sbox_sub(x)
        x = _permute(x, P)
        l, r = r, [l[j] ^ x[j] for j in range(32)]
    return _permute(r + l, IP_1)


def str_enc(data: str, first_key: str, second_key=None, third_key=None) -> str:
    """对应 JS 的 strEnc（只支持单密钥，够用了）。"""
    leng = len(data)
    first_key_bt = get_key_bytes(first_key) if first_key else []
    enc_data = ''

    if leng > 0:
        if leng < 4:
            bt = str_to_bt(data)
            enc_byte = bt
            for kb in first_key_bt:
                enc_byte = enc(enc_byte, kb)
            enc_data = bt64_to_hex(enc_byte)
        else:
            iterator = leng // 4
            remainder = leng % 4
            for i in range(iterator):
                temp_data = data[i * 4:i * 4 + 4]
                temp_byte = str_to_bt(temp_data)
                enc_byte = temp_byte
                for kb in first_key_bt:
                    enc_byte = enc(enc_byte, kb)
                enc_data += bt64_to_hex(enc_byte)
            if remainder > 0:
                temp_data = data[iterator * 4:]
                temp_byte = str_to_bt(temp_data)
                enc_byte = temp_byte
                for kb in first_key_bt:
                    enc_byte = enc(enc_byte, kb)
                enc_data += bt64_to_hex(enc_byte)
    return enc_data


if __name__ == '__main__':
    # 自测：与 JS 实现对照（用固定数据）
    print('strEnc("test", "12345678") =', str_enc('test', '12345678'))
