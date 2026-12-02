"""Mirror shared gateway modules into the independently hosted Sites source."""
from pathlib import Path
import shutil

root = Path(__file__).resolve().parents[1]
source = root / "supabase/functions/journal-gateway"
target = root / "integrations/chatgpt"
shutil.copy2(source / "core.js", target / "core.js")
shutil.copy2(source / "index.ts", target / "edge.ts")
shutil.copytree(source / "domain", target / "domain", dirs_exist_ok=True)
print("Synchronized canonical gateway modules")
