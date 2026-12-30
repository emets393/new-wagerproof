import assert from 'node:assert/strict';
import { build } from 'esbuild';
import test from 'node:test';
const bundle = await build({entryPoints:['src/mcp-handler.ts'],bundle:true,platform:'node',format:'cjs',write:false,packages:'bundle'});
const mod = { exports:{} };
import { createRequire } from 'node:module';
new Function('module','exports','require',bundle.outputFiles[0].text)(mod,mod.exports,createRequire(import.meta.url));
const {mcpApiHandler} = mod.exports;
const env = { ALLOWED_ORIGINS:'', TOKEN_ENC_KEY:btoa('x'.repeat(32)), MAIN_URL:'https://main.test', CFB_URL:'https://sports.test',
  MAIN_ANON_KEY:'anon', MAIN_SERVICE_ROLE_KEY:'service', CFB_ANON_KEY:'anon', OAUTH_KV:{get:async()=>null}};
const props = { grantId:'private-grant',userId:'private-account',scope:['wagerproof:read'] };
const call = (name,args={})=>({jsonrpc:'2.0',id:1,method:'tools/call',params:{name,arguments:args}});
async function request(body, mock, identity=props, config=env) {
  const logs=[], original=console.log, old=globalThis.fetch;
  console.log = value=>logs.push(value);
  globalThis.fetch = mock;
  try {
    const res = await mcpApiHandler.fetch(new Request('https://worker.test/mcp',{method:'POST',body:JSON.stringify(body)}),config,{props:identity});
    const output=await res.json();
    assert.doesNotMatch(JSON.stringify(logs),/private-|secret|https:|service/);
    return {logs,output};
  } finally { console.log=original; globalThis.fetch=old; }
}
test('one outcome per attempt, no achievement writes, no raw inputs or errors',async()=>{
  const reads=[];
  const {logs,output}=await request([null,{method:'ping',id:2},call('private-name'),call('get_market_odds',{sport:'nba',team:'private-team'}),
    call('list_my_agents'),call('get_sport_predictions',{sport:'nba'})],async(url,init)=>{
      reads.push(init.method);
      return String(url).includes('sports.test') ? Response.json({message:'private-backend'},{status:500}):Response.json([]);
    });
  assert.deepEqual(reads,['GET','GET']);
  assert.deepEqual(logs.map(l=>l.code).sort(),['empty','reconnect','unknown','upstream']);
  assert.equal(new Set(logs.map(l=>l.account)).size,1);
  assert.match(logs[0].account,/^[0-9a-f]{32}$/);
  assert.doesNotMatch(JSON.stringify(output),/private-backend|private-name/);
  assert.equal(output.at(-1).result.isError,true);
});

const cached = { ...env, CFB_SERVICE_ROLE_KEY:'warehouse', OAUTH_KV:{
  get:async()=>({userId:props.userId,accessToken:'private-jwt',expiresAt:Date.now()+90000})
}};
test('schema validation and scope fail before any request',async()=>{
  let reads=0;
  const bad=async()=>{reads++;throw Error('private-error')};
  const {logs}=await request([call('get_sport_predictions',{sport:'nba',date:'2026-02-29'}),
    call('list_my_agent_picks',{limit:-1}),call('get_game_detail',{sport:'nba'}),
    call('list_my_agents',{userId:'private-other'}),call('list_my_agents',[]),
    call('search_games',{query:'  '}),call('get_market_odds',{sport:'bad'})],bad);
  assert.deepEqual(logs.map(l=>l.code),Array(7).fill('invalid'));
  assert.equal((await request(call('list_my_agents'),bad,{...props,scope:['offline_access']})).logs[0].code,'reconnect');
  assert.equal(reads,0);
});
test('concurrent expired reads rotate once, bind owner, use JWT and preserve stale-id empty result',async()=>{
  const writes=[],auth=[];let exchanges=0;
  const config={...env,OAUTH_KV:{get:async key=>key.startsWith('access:')?
    {userId:props.userId,accessToken:'stale',expiresAt:1}:'private-refresh',put:async(...args)=>writes.push(args)}};
  const mock=async(url,init)=>{
    if(String(url).includes('/auth/')){
      exchanges++;
      return Response.json({access_token:'private-jwt',refresh_token:'private-rotated',expires_in:3600,user:{id:props.userId}});
    }
    auth.push(new Headers(init.headers).get('authorization'));
    return Response.json([]);
  };
  const {logs}=await request([call('list_my_agents'),call('get_agent_performance',{agent_id:'obsolete'})],mock,props,config);
  assert.equal(exchanges,1);assert.deepEqual(auth,['Bearer private-jwt','Bearer private-jwt']);
  assert.equal(writes.length,2);assert.match(writes[0][1],/^enc:/);
  assert.deepEqual(logs.map(l=>l.code),['empty','empty']);
  const mismatch=await request(call('list_my_agents'),mock,{...props,userId:'private-other'},config);
  assert.equal(mismatch.logs[0].code,'reconnect');assert.equal(writes.length,2);assert.equal(auth.length,2);
});
test('SQL schema, syntax, budget, RLS, upstream and timeout remain distinct',async()=>{
  for(const [status,code,expected] of [[400,'42703','schema'],[400,'42601','expression'],[429,'','limited'],
    [403,'','forbidden'],[504,'','timeout'],[400,'57014','timeout'],[500,'','upstream']]){
    const {logs,output}=await request(call('query_sports_database',{sql:'SELECT 1'}),
      async()=>Response.json({code,message:'private-error'},{status}),props,cached);
    assert.equal(logs[0].code,expected);assert.equal(output.result.isError,true);
    assert.doesNotMatch(JSON.stringify(output),/private-error/);
  }
});
test('failed primary requests cannot masquerade as empty slates',async()=>{
  const {logs}=await request([call('get_game_detail',{sport:'nba',away_team:'a',home_team:'b'}),
    call('search_games',{query:'test'}),...['mlb','nfl','cfb'].map(sport=>call('get_sport_predictions',{sport}))],
    async()=>Response.json({message:'private-error'},{status:500}));
  assert.deepEqual(logs.map(l=>l.code),Array(5).fill('upstream'));
});
test('missing odds and coverage stay missing; postponed MLB is empty',async()=>{
  const {output,logs}=await request([call('get_sport_predictions',{sport:'NBA',date:'2024-02-29'}),
    call('get_sport_predictions',{sport:'mlb'})],async url=>Response.json(
      String(url).includes('nba_input_values_view')?[{game_id:1,home_team:'h',away_team:'a',home_moneyline:-150}]:
      String(url).includes('mlb_games_today')?[{is_postponed:true}]:[]));
  const game=output[0].result.structuredContent.games[0];
  assert.equal(game.vegas_lines.away_ml,null);assert.equal(game.model_predictions,null);
  assert.deepEqual(logs.map(l=>l.code).sort(),['empty','ok']);
});
test('late UTC football kickoff matches its Eastern calendar day only',async()=>{
  const mock=async url=>Response.json(String(url).includes('cfb_slate_feed')?
    (String(url).includes('limit=1')?[{season:2026,week:1}]:[{home_team:'Test',away_team:'Away',kickoff:'2026-09-04T02:00:00Z'}]):[]);
  const {output}=await request(['2026-09-03','2026-09-04'].map(date=>call('get_game_detail',
    {sport:'cfb',date,home_team:'Test',away_team:'Away'})),mock);
  assert.deepEqual(output.map(r=>r.result.structuredContent.found),[true,false]);
});
test('revoked refresh prompts reconnection, never retries as service',async()=>{
  let attempts=0;
  const {output,logs}=await request(call('list_my_agents'),async()=>{
    attempts++;return Response.json({message:'private-backend'},{status:400});
  },props,{...env,OAUTH_KV:{get:async key=>key.startsWith('grant:')?'private-token':null}});
  assert.equal(attempts,1);assert.equal(logs[0].code,'reconnect');
  assert.match(output.result.content[0].text,/Reconnect WagerProof/);
});
test('partial search is disclosed and exceptions still terminate',async()=>{
  const {logs,output}=await request(call('search_games',{query:'Team'}),async url=>
    String(url).includes('nba_input')?Response.json({message:'private-failure'},{status:500}):Response.json([]));
  assert.equal(logs[0].code,'partial');assert.equal(output.result.structuredContent.partial,true);
  const failed=await request(call('list_my_agents'),undefined,props,{...env,OAUTH_KV:{get:async()=>{throw Error('private-error')}}});
  assert.equal(failed.logs[0].code,'exception');
});
