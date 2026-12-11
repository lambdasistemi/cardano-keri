import {readFileSync} from 'node:fs';
const cases=JSON.parse(readFileSync(process.argv[2])).cases;
const rawKey = s => '#"'+Buffer.from('A'+s.slice(1),'base64url').subarray(1).toString('hex')+'"';
console.log('//// Generated from #589 first-seen and rival event bytes.\nuse cardano_keri/checkpoint/rival_evidence.{RivalClaim, canonical_structure, open_digest}\nuse cardano_keri/checkpoint/threshold.{Unweighted}\nuse cardano_keri/checkpoint/message.{qb64_aid}');
// the gaps the opener declares (rival_evidence.ak): the canonical JSON text it writes is the only spelling it matches
const gap = { D09: 'cbor_serialization', D10: 'integer_threshold' };
const why = {
  D09: 'the rival is a CBOR serialization and the opener matches JSON text only',
  D10: 'the rival spells its signing threshold as an integer and the opener writes a string',
};
for (const c of cases.filter(c => ['D09','D10'].includes(c.id))) {
  const first=c.steps.find(s=>s.role==='accepted');
  const decoded=JSON.parse(first.raw);
  for (const step of [first,c.steps.find(s=>s.role==='rival')]) {
    const b=step.raw.startsWith('hex:')?Buffer.from(step.raw.slice(4),'hex'):Buffer.from(step.raw);
    const list=xs=>'['+xs.map(rawKey).join(', ')+']';
    if (decoded.br.length || decoded.ba.length || decoded.bt!=='0') throw Error('unexpected witness fields');
    const rival = step.role === 'rival';
    const name = rival ? `${c.id.toLowerCase()}_rival_${gap[c.id]}_is_refused_by_the_opener` : `${c.id.toLowerCase()}_${step.role}_opens_own_said`;
    const lead = rival ? `/// Refused today: ${why[c.id]}. #576 (the spelled wire domain) turns this into an acceptance of the rival's own SAID ${step.said}.\n` : '';
    const verdict = rival
      ? `and {
    !canonical_structure(claim, bytes),
    open_digest(claim, bytes) == None,
  }`
      : `when open_digest(claim, bytes) is {
    Some(digest) -> qb64_aid(digest) == "${step.said}"
    None -> False
  }`;
    console.log(`${lead}test ${name}() {
  let claim = RivalClaim {
    aid: ${rawKey(decoded.i)}, sn: ${parseInt(decoded.s,16)}, prior: "${decoded.p}",
    cur_keys: ${list(decoded.k)}, cur_threshold: Unweighted(${Number(decoded.kt)}),
    next_keys: ${list(decoded.n)}, next_threshold: Unweighted(${Number(decoded.nt)}),
    toad: 0, cuts: [], adds: [],
  }
  let bytes = #"${b.toString('hex')}"
  ${verdict}
}`);
  }
}
