const needs = JSON.parse(process.env.CI_NEEDS);
if (needs.plan?.result !== 'success') throw new Error('Planning/static checks did not succeed');
for (const [job, flag] of [['android','android'],['kmp','kmp'],['swift-unit','ios'],['swift-and-app','ios']]) {
  if (!['true','false'].includes(needs.plan.outputs?.[flag])) throw new Error(`Missing/invalid plan flag: ${flag}`);
  const required = needs.plan.outputs[flag] === 'true';
  const result = needs[job]?.result;
  if (required ? result !== 'success' : !['success','skipped'].includes(result)) {
    throw new Error(`${job}: required=${required}, result=${result}`);
  }
}
console.log('PASS: every required job succeeded');
