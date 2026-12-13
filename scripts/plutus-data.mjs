// Plutus Data values and their canonical serialisation (the `serialiseData` builtin), written once for the
// generators that need bytes the on-chain `serialise_data` and the Haskell `canonicalCborData` agree with.
import { blake2b, hex, unhex } from './application-support.mjs';

export const I = (n) => ({ t: 'I', n: BigInt(n) });
export const B = (h) => ({ t: 'B', h });
export const L = (xs) => ({ t: 'L', xs });
export const C = (i, xs) => ({ t: 'C', i, xs });

const head = (major, n) => {
  const m = major << 5;
  if (n < 24n) return Uint8Array.of(m | Number(n));
  const w = n < 0x100n ? 1 : n < 0x10000n ? 2 : n < 0x100000000n ? 4 : 8;
  const code = { 1: 24, 2: 25, 4: 26, 8: 27 }[w];
  const out = [m | code];
  for (let k = w - 1; k >= 0; k--) out.push(Number((n >> BigInt(8 * k)) & 0xffn));
  return Uint8Array.from(out);
};
const cat = (...ps) => Uint8Array.from(ps.flatMap((p) => [...p]));
export const ser = (d) => {
  switch (d.t) {
    case 'I':
      if (d.n >= 0n && d.n < 1n << 64n) return head(0, d.n);
      if (d.n < 0n && -1n - d.n < 1n << 64n) return head(1, -1n - d.n);
      throw new Error(`integer ${d.n} needs a bignum, which these vectors never use`);
    case 'B': {
      const b = unhex(d.h);
      if (b.length <= 64) return cat(head(2, BigInt(b.length)), b);
      const chunks = [];
      for (let o = 0; o < b.length; o += 64) chunks.push(cat(head(2, BigInt(Math.min(64, b.length - o))), b.subarray(o, o + 64)));
      return cat(Uint8Array.of(0x5f), ...chunks, Uint8Array.of(0xff));
    }
    case 'L':
      return d.xs.length === 0 ? head(4, 0n) : cat(Uint8Array.of(0x9f), ...d.xs.map(ser), Uint8Array.of(0xff));
    case 'C': {
      const tag = d.i < 7 ? 121 + d.i : d.i < 128 ? 1280 + (d.i - 7) : null;
      if (tag === null) throw new Error('constructor index out of range');
      return cat(head(6, BigInt(tag)), ser(L(d.xs)));
    }
    default: throw new Error(`not Data: ${JSON.stringify(d)}`);
  }
};


// --- the token-name encoding of the design page ---------------------------------------------------------------
export const DOMAIN = 'cardano-keri/freshness-attestation/v1';
export const DOMAIN_HEX = Buffer.from(DOMAIN, 'utf8').toString('hex');
export const keysData = (k) => C(0, [L(k.keys.map(B)), k.threshold]);
export const attestationData = (f) => C(0, [
  B(DOMAIN_HEX), B(f.registry), B(f.aid), I(f.s), B(f.d), I(f.ee), keysData(f.k), keysData(f.n), I(f.attestedAt), I(f.count),
]);
export const nameOf = (f) => hex(blake2b(ser(attestationData(f)), 32));

