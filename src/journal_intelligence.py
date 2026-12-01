"""Deterministic research calculations and conversational completeness checks."""
import math

def number(value):
    return isinstance(value,(int,float)) and not isinstance(value,bool) and math.isfinite(value)

def assess_trade(facts):
    """Only supplied facts are evaluated. Missing fields are not zero."""
    missing=[]
    questions={
        "strategy_id":"Which strategy and version did you use?",
        "direction":"Was this a buy or sell?",
        "entry_price":"What was your actual entry price?",
        "initial_stop":"What was your original stop loss?",
        "target_price":"What was your initial take profit?",
        "risk_amount":"How much money did you initially risk?",
        "currency":"What is the account currency?",
        "entry_time":"When did you enter (including timezone)?",
        "exit_price":"What was your actual exit price?",
        "net_pnl":"What was the final net P&L after costs?",
        "exit_time":"When did you close the trade?",
    }
    status=facts.get("status","observation")
    required=[]
    if status in {"executed","closed"}:
        required=["strategy_id","direction","entry_price","initial_stop","target_price","risk_amount","currency","entry_time"]
    if status=="closed":
        required+=["exit_price","net_pnl","exit_time"]
    for k in required:
        if facts.get(k) is None or facts.get(k)=="":
            missing.append(k)
    result={"missing":missing,"next_question":questions[missing[0]] if missing else None,"metrics":{},"warnings":[]}
    m=result["metrics"]
    e,s,t,x,r,p=[facts.get(k) for k in ("entry_price","initial_stop","target_price","exit_price","risk_amount","net_pnl")]
    d={"long":1,"short":-1}.get(facts.get("direction"))
    if d and number(e) and number(s):
        distance=d*(e-s)
        if distance>0:
            m["initial_stop_distance"]=distance
            if number(t) and d*(t-e)>0:
                m["planned_rr"]=d*(t-e)/distance
            elif number(t):
                result["warnings"].append("Target on wrong side of entry")
            if status=="closed" and number(x):
                m["price_based_r_estimate"]=d*(x-e)/distance
        else:
            result["warnings"].append("Initial stop on wrong side of entry")
    if status=="closed" and number(r) and r>0 and number(p):
        m["realised_r"]=p/r
    return result

def performance(records):
    """Group by strategy version, instrument, setup and currency; never mix currencies."""
    groups={}
    for f in records:
        if f.get("status")!="closed" or f.get("user_confirmed") is not True or not number(f.get("net_pnl")) or not f.get("currency"):
            continue
        key=tuple(f.get(k) or "unknown" for k in ("strategy_id","symbol","setup","currency"))
        groups.setdefault(key,[]).append(f)
    output=[]
    for key,rows in groups.items():
        pnl=[r["net_pnl"] for r in rows]
        wins=sum(v>0 for v in pnl); losses=sum(v<0 for v in pnl)
        pos=sum(v for v in pnl if v>0); neg=-sum(v for v in pnl if v<0)
        rs=[v for r in rows if (v:=assess_trade(r)["metrics"].get("realised_r")) is not None]
        output.append(dict(zip(("strategy_id","symbol","setup","currency"),key),trades=len(rows),wins=wins,losses=losses,breakeven=len(rows)-wins-losses,win_rate=wins/len(rows),net_pnl=sum(pnl),expectancy=sum(pnl)/len(rows),profit_factor=pos/neg if neg else None,mean_r=sum(rs)/len(rs) if rs else None,r_coverage=len(rs),small_sample=len(rows)<30))
    return output

def schematic(spec):
    """Validate image-derived normalized points; do not imply OHLC reconstruction."""
    if not isinstance(spec,dict) or spec.get("basis")!="schematic":
        raise ValueError("Only explicitly labelled schematic charts supported")
    def points(seq):
        if not isinstance(seq,list) or not 2<=len(seq)<=1000:
            raise ValueError("Expected 2–1000 points")
        for p in seq:
            if not isinstance(p,list) or len(p)!=2 or not all(number(v) and 0<=v<=1 for v in p):
                raise ValueError("Points must be normalized x/y pairs")
        return seq
    lines=[]
    for line in spec.get("trendlines",[]):
        lines.append({"points":points(line["points"]),"timeframe":str(line.get("timeframe","unknown")),"label":str(line.get("label",""))})
    return {"basis":"schematic","price_path":points(spec["price_path"]),"trendlines":lines}
