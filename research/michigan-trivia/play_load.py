"""Apply play_schema.sql (the /play party-game backend) to the CFB Supabase project."""
import os
import load_supabase as L

L.sql(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "play_schema.sql")).read())
print("play schema applied")
