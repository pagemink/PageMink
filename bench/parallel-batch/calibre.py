"""Convert every EPUB in a folder to AZW3 with Calibre, several books at once.

usage: python3 calibre.py BOOKS_DIR OUTPUT_DIR JOBS RESULTS_JSON
Each result is [seconds since start, exit code, file name], in finishing order.
"""
import json
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

books, output, jobs, results = Path(sys.argv[1]), Path(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
output.mkdir(parents=True, exist_ok=True)
finished = []
start = time.time()


def convert(book):
    target = output / f"{book.stem}.azw3"
    run = subprocess.run(["ebook-convert", str(book), str(target)], capture_output=True)
    finished.append([round(time.time() - start, 3), run.returncode, book.name])


with ThreadPoolExecutor(jobs) as pool:
    list(pool.map(convert, sorted(books.glob("*.epub"))))

Path(results).write_text(json.dumps(finished))
print(f"{len(finished)} books, {finished[-1][0]} s, {sum(1 for f in finished if f[1])} failures")
