"""Conservative historical workbook mapping. Unknown facts are not guessed."""
from io import BytesIO
from decimal import Decimal, InvalidOperation
import hashlib
import json
import zipfile
import pandas as pd

FIELDS=["symbol","direction","entry_time","exit_time","entry_price","exit_price","quantity","net_pnl","return_pct","commission","planned_stop_price"]

def read_workbook(data, filename):
    if not data or len(data)>10*1024*1024:
        raise ValueError("Import files must be between 1 byte and 10 MiB.")
    if filename.lower().endswith(".xlsx"):
        try:
            with zipfile.ZipFile(BytesIO(data)) as archive:
                if sum(item.file_size for item in archive.infolist())>100*1024*1024:
                    raise ValueError("Workbook expands beyond the import limit.")
        except zipfile.BadZipFile:
            raise ValueError("The XLSX workbook is corrupt or is not an XLSX file.") from None
        frame=pd.read_excel(BytesIO(data),engine="openpyxl")
    elif filename.lower().endswith(".csv"):
        frame=pd.read_csv(BytesIO(data))
    else:
        raise ValueError("Use a CSV or XLSX workbook.")
    if len(frame)>10000 or len(frame.columns)>100:
        raise ValueError("Split imports larger than 10,000 rows or 100 columns.")
    return frame

def map_workbook(frame,mapping,source_sha256,timezone):
    if len(source_sha256)!=64:
        raise ValueError("Original source checksum is required.")
    required={"symbol","direction","entry_time","exit_time"}
    if not required.issubset({key for key,value in mapping.items() if value}):
        raise ValueError("Map instrument, direction, entry time and exit time.")
    rows,errors=[],[]
    def numeric(value):
        if pd.isna(value) or str(value).strip()=="":return None
        try:
            d=Decimal(str(value).replace(",",""))
            if not d.is_finite():raise ValueError("Non-finite number")
            return float(d)
        except (InvalidOperation,TypeError):raise ValueError("Unreadable numeric field") from None
    def time(value):
        if isinstance(value,(int,float)):raise ValueError("Numeric timestamps need explicit source conversion")
        t=pd.to_datetime(value,errors="raise")
        if pd.isna(t):raise ValueError("Missing timestamp")
        return t.tz_localize(timezone,ambiguous="raise",nonexistent="raise") if t.tzinfo is None else t
    for index,raw in frame.iterrows():
        try:
            values={field:raw[column] for field,column in mapping.items() if column}
            direction=str(values["direction"]).strip().lower()
            if direction not in {"long","short","buy","sell"}:raise ValueError("Unrecognised direction")
            start,end=time(values["entry_time"]),time(values["exit_time"])
            if end<start:raise ValueError("Exit precedes entry")
            row={field:numeric(values.get(field)) for field in FIELDS if field not in {"symbol","direction","entry_time","exit_time"}}
            for field in ["entry_price","exit_price","quantity","planned_stop_price"]:
                if row[field] is not None and row[field]<=0:raise ValueError(field+" must be positive when supplied")
            raw_values={str(k):None if pd.isna(v) else str(v) for k,v in raw.items()}
            row.update(trade_uid=hashlib.sha256(f"{source_sha256}|{index}".encode()).hexdigest(),trade_number=len(rows)+1,
                symbol=str(values["symbol"]).strip().upper(),direction="Long" if direction in {"long","buy"} else "Short",
                entry_time=start,exit_time=end,duration_seconds=int((end-start).total_seconds()),followed_rules=None,
                trade_notes=json.dumps({"source_sha256":source_sha256,"source_row":str(index),"original_row":raw_values,"mapping":mapping,"source_timezone":timezone}),
                entry_signal="Historical import",exit_signal="Historical import")
            if not row["symbol"]:raise ValueError("Missing symbol")
            rows.append(row)
        except (ValueError,TypeError,KeyError) as error:
            errors.append({"row":str(index),"error":str(error)})
    return pd.DataFrame(rows),errors
