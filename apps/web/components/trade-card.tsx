import type {Trade} from '@/lib/trades';
import {formatTime,safeImageUrl,unknown} from '@/lib/trades';
import {PositionDrawing} from './position-drawing';
function NoteList({notes,empty}:{notes?:string[]|null;empty:string}){return notes?.length?<ul className="note-list">{notes.map((note,i)=><li key={i}>{note}</li>)}</ul>:<p className="muted">{empty}</p>;}
export function TradeCard({trade}:{trade:Trade}){
 const state=unknown(trade.status);const levels=[['Entry',trade.entry],['Initial stop',trade.stop],['Target(s)',trade.targets?.join(' · ')]];
 return <article className="trade-card" aria-labelledby={'trade-'+trade.id}>
  {trade.synthetic?<p className="eyebrow">Synthetic development fixture</p>:null}{trade.stale?<p className="notice">Needs update · over 24 hours since last update. No price check implied.</p>:null}<div className="trade-heading"><div><p className="eyebrow">{unknown(trade.asset_class)} · {unknown(trade.direction)}</p><h2 id={'trade-'+trade.id}>{unknown(trade.instrument)}</h2></div><span className={'status status-'+state.toLowerCase()}>{state}</span></div>
  <dl className="trade-facts"><div><dt>Strategy</dt><dd>{unknown(trade.strategy_name)}</dd></div><div><dt>Setup</dt><dd>{unknown(trade.setup_type)}</dd></div><div><dt>Analysis / entry timeframe</dt><dd>{unknown(trade.analysis_timeframe)} / {unknown(trade.entry_timeframe)}</dd></div><div><dt>Session</dt><dd>{unknown(trade.session)}</dd></div></dl>
  <div className="levels" aria-label="Recorded levels">{levels.map(([label,value])=><div key={label}><span>{label}</span><strong>{unknown(value)}</strong></div>)}</div>
  <PositionDrawing entry={trade.entry} stop={trade.stop} targets={trade.targets} direction={trade.direction}/>
  <div className="notes"><section><h3>My notes</h3><NoteList notes={trade.user_note_simple} empty="No simplified notes recorded."/>{trade.user_note_raw?<details><summary>Read my exact words</summary><p className="verbatim">{trade.user_note_raw}</p></details>:null}</section><section><h3>AI notes <span className="ai-label">AI interpretation</span></h3><NoteList notes={trade.ai_note_simple} empty="No AI notes recorded."/></section></div>
  {trade.image_refs?.length?<div className="evidence"><h3>Original evidence</h3>{trade.image_refs.map((image,i)=>{const url=safeImageUrl(image.image_url||image.url);return url?<a key={image.id||i} href={url} target="_blank" rel="noreferrer">{image.filename||'Open private image'}</a>:<p className="muted" key={image.id||i}>{image.filename||'Image'} · {image.status==='stored'?'Stored privately; open through the development journal.':'Image not stored — use the upload link returned in ChatGPT.'}</p>;})}</div>:null}
  <footer><span>Opened {formatTime(trade.opened_at)} · London time</span><span className="record-id">Case {trade.case_id}</span></footer>
 </article>;
}
