export async function run({ shot, click, sleep, dump, js, send }) {
  const see = async (n) => { await shot(n); console.log('\n##', n, (await dump()).replace(/( \| B:(Present|Present & voting|Absent))+/g, '').replace(/( \| B:(Turkey|Germany|Japan|Brazil|France|India|Kenya|China|United States|United Kingdom|Canada|Mexico|Egypt|Norway|South Africa|Indonesia|Italy|Spain))+/g, ' [countries]').slice(0, 800)) }
  const type = async (selector, text) => { await js(`document.querySelector(${JSON.stringify(selector)}).focus()`); await send('Input.insertText', { text }); await sleep(300) }
  await shot('setup')
  await click('^Start committee'); await shot('roll0')
  for (let i = 0; i < 5; i++) { await click('^Present( &|$)', i * 2); await shot('roll' + (i + 1)) }
  await click('^All present'); await shot('rollall')
  await click('Finish roll call'); await click('Continue to Committee'); await shot('gsl0')
  let i = 0
  for (const c of ['Turkey', 'Japan', 'Brazil', 'Kenya']) { await click('^' + c + '$'); await shot('gsl' + ++i) }
  await click('Start speeches'); await see('spk0')
  await click('Space|Start / pause')
  for (let k = 1; k <= 8; k++) { await sleep(650); await shot('spk' + k) }
  await click('^Motions$'); await click('^Moderated caucus$'); await click('^France$'); await see('mot0')
  await click('^Add motion'); await see('mot1')
  await click('^Vote$'); await type('input[type=text], input:not([type])', 'Draft Resolution 1.1'); await shot('vote0')
  await click('^Open vote'); await see('vote1')
  for (let k = 0; k < 11; k++) { await click('^Yes$', k); if (k % 2) await shot('vote2_' + String(k).padStart(2, '0')) }
  await see('vote3')
  // the sign-in page, with the no-account button the video points at
  await send('Page.navigate', { url: 'http://localhost:5199/' }); await sleep(3000); await shot('login')
  console.log('LOGIN', await js(`location.pathname + ' ' + JSON.stringify([...document.querySelectorAll('a.demo')].map(a=>{const r=a.getBoundingClientRect();return [r.x*2,r.y*2,r.width*2,r.height*2]}))`))
}
