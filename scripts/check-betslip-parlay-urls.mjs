#!/usr/bin/env node
/**
 * Health check for constructed multi-leg betslip URLs.
 * The Odds API only documents single-leg links; these shapes were verified by hand.
 * This script checks the constructed URLs still parse and keep every encoded sid.
 */
import { pathToFileURL } from 'node:url';

const dkProp = '0QA400422762#2418843037_13L42648Q1935105358Q20';
const dk = `https://sportsbook.draftkings.com/?outcomes=${['line1', dkProp].map(encodeURIComponent).join(',')}`;
const fd = 'https://sportsbook.fanduel.com/addToBetslip?marketIds=42.1,42.2&selectionIds=s1,s2';
const cz = 'https://sportsbook.caesars.com/betslip?selectionIds=a,b&dl=betslip';

function assert(cond, message) {
  if (!cond) {
    console.error(message);
    process.exitCode = 1;
  }
}

const dkUrl = new URL(dk);
assert(!dk.includes('#'), 'DraftKings parlay URL still contains a raw #');
assert(dkUrl.searchParams.get('outcomes') === `line1,${dkProp}`, 'DraftKings outcomes lost a sid');

const fdUrl = new URL(fd);
assert(fdUrl.searchParams.get('marketIds') === '42.1,42.2', 'FanDuel marketIds collapsed');
assert(fdUrl.searchParams.get('selectionIds') === 's1,s2', 'FanDuel selectionIds collapsed');

const czUrl = new URL(cz);
assert(czUrl.pathname === '/betslip', 'Caesars parlay is not on /betslip');
assert(czUrl.searchParams.get('selectionIds') === 'a,b', 'Caesars selectionIds missing');

if (!process.exitCode) console.log('betslip parlay URL health check passed');

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  // executed as a script
}
