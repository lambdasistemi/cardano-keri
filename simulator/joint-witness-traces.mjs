// Bind the Lean writer histories to the funded registration and paid rotations of the connected simulator.
const swap = id => id === 1 ? 11 : id === 11 ? 1 : id;
function bodyForBooking(body) {
  return {...body, aid: swap(body.aid), keys: body.keys.map(swap), nextKeys: body.nextKeys.map(swap),
    adds: body.adds.map(swap), cuts: body.cuts.map(swap)};
}
function signedForBooking(signed) {
  const signatures = items => items.map(item => ({...item, signer: swap(item.signer), event: bodyForBooking(item.event)}));
  return {...signed, event: bodyForBooking(signed.event), receipts: signatures(signed.receipts), signatures: signatures(signed.signatures)};
}
export function protectedTrace(template, name, opening, roster, rotations, bound) {
  const first = template.cells[0];
  const env = structuredClone(first.env);
  const table = env.find(([aid]) => aid === first.command.register.aid)[1].writers;
  table.inceptions[0].signed = signedForBooking(opening);
  table.inceptions[0].witnesses = roster.map(swap);
  table.rotations = rotations.map((event, index) => ({...table.rotations[index], signed: signedForBooking(event)}));
  // These journeys compare nothing, and a system with a bound takes no sample comparison.
  for (const [, local] of env) {
    local.duplicityAt = [];
    delete local.stated;
  }
  const cells = template.cells.slice(0, rotations.length + 1).map(cell => ({name: cell.name, command: cell.command, params: first.params, env}));
  return {name, deployment: template.deployment, maxEquivocators: bound, cells};
}

export function rotationTrace(template, row) {
  let prior = row.prior;
  const steps = [row.event];
  while (prior.rotation) {
    steps.unshift(prior.rotation.event);
    prior = prior.rotation.previous;
  }
  return protectedTrace(template, row.name, prior.inception.event, prior.inception.witnesses, steps, row.faultBound);
}

export function parseBound(text) {
  if (!/^(0|[1-9]\d*)$/.test(text)) throw Error('maximum equivocators must be a natural number');
  return BigInt(text) <= BigInt(Number.MAX_SAFE_INTEGER) ? Number(text) : text;
}
