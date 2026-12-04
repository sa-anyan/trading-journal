/** Geometry only: financial R and risk calculations belong to the shared server. */
export function PositionDrawing({entry,stop,targets,direction}:{entry?:string|null;stop?:string|null;targets?:string[]|null;direction?:string|null}){
 const prices=[entry,stop,...(targets||[])].map(value=>value?Number(value):NaN);
 if(!entry||!stop||!targets?.length||!prices.every(value=>Number.isFinite(value)&&value>0)||!['long','short'].includes((direction||'').toLowerCase()))return <p className="level-notice">Needs levels · missing prices or direction have not been guessed.</p>;
 const low=Math.min(...prices),high=Math.max(...prices);
 if(high===low)return <p className="level-notice">Needs levels · distinct entry, stop and target levels are required.</p>;
 const y=(price:number)=>24+(high-price)/(high-low)*120;
 const entryY=y(prices[0]),stopY=y(prices[1]),targetY=y(prices[2]);
 return <figure className="position-drawing"><svg viewBox="0 0 440 176" role="img" aria-label={'Schematic '+direction+' position using recorded entry, initial stop and targets'}>
  <rect x="20" y={Math.min(entryY,stopY)} width="240" height={Math.abs(entryY-stopY)} className="risk-zone"/>
  <rect x="20" y={Math.min(entryY,targetY)} width="240" height={Math.abs(entryY-targetY)} className="reward-zone"/>
  {prices.map((price,index)=><g key={index}><line x1="20" x2="268" y1={y(price)} y2={y(price)} className={index===0?'entry-line':'level-line'}/><text x="280" y={y(price)+4}>{index===0?'Entry':index===1?'Initial stop':'Target '+(index-1)} · {index===0?entry:index===1?stop:targets[index-2]}</text></g>)}
 </svg><figcaption>Recorded levels · schematic, not market price history</figcaption></figure>;
}
