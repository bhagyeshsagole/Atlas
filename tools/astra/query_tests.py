#!/usr/bin/env python3
"""Run every table read in the app against the migrated schema.

A column that does not exist fails at run time, and many callers ignore the error, so
the screen only looks empty. This finds each `.from(...).select(...)` in the source and
asks the local database to plan it. It also compares the Swift type of the answer with the
columns, because one value that is missing or null makes the whole list fail.
"""
import json
from pathlib import Path
import re
import sys
from urllib.error import HTTPError
from urllib.parse import quote
from urllib.request import Request, urlopen

import localdb as local

CALL = re.compile(r'\.from\("(\w+)"\)(.*?)(?=\.from\("|\Z)', re.S)
FILTER = re.compile(r'\.(eq|neq|gte?|lte?|in|is|order|or|not|like|ilike)\(\s*"([^"\\]+)"')

# A column list is one line or a multiline literal.
SELECT = re.compile(r'\.select\(\s*(?:"""(.*?)"""|"((?:[^"\\]|\\.)*)")?', re.S)
skipped = []

# The declared type of the answer, just before the call. A type that is inferred is not checked here.
ANSWER = re.compile(r':\s*\[?([A-Z]\w*(?:\.[A-Z]\w*)*)\]?\??\s*=\s*\(?\s*(?:try[?!]?\s+)?(?:await\s+)?[\w.]*\s*$')
STRUCT = re.compile(r'\bstruct (\w+)[^{\n]*\{')
FIELD = re.compile(r'^\s*(?:(?:private|fileprivate|internal)(?:\(set\))?\s+)*(?:let|var) (\w+): ([^={\n/]+?)\s*(?://.*)?$', re.M)


def structs(text):
    """Every struct with its position and its own stored fields."""
    for match in STRUCT.finditer(text):
        depth, end = 1, match.end()
        while depth and end < len(text):
            depth += {"{": 1, "}": -1}.get(text[end], 0)
            end += 1
        body, own, depth = text[match.end():end-1], [], 0
        for char in body:  # Leave out what is nested.
            depth -= char == "}"
            own.append(char if depth == 0 or char == "\n" else "")
            depth += char == "{"
        # Several fields can share a line.
        body = "".join(own).replace(";", "\n")
        if "CodingKeys" not in body:
            yield match.start(), match[1], dict(FIELD.findall(body))


def answer(text, start, files):
    """The fields of the type that the call at `start` decodes."""
    match = ANSWER.search(text[max(0, start-200):start])
    if not match:
        return None
    name = match[1].split(".")[-1]
    here = [(at, fields) for at, found, fields in structs(text) if found == name]
    before = [fields for at, fields in here if at < start]
    if here:
        return before[-1] if before else here[0][1]
    # From another file only a type at the top level can be meant.
    elsewhere = [fields for other in files.values() for at, found, fields in structs(other)
                 if found == name and (at == 0 or other[at-1] == "\n")]
    return elsewhere[0] if len(elsewhere) == 1 else None


def selected(columns):
    """The names in the answer. An embedded table is under its own name or its alias."""
    flat = re.sub(r"\((?:[^()]|\([^()]*\))*\)", "()", columns)
    return {re.split(r"[!(]", part.split(":")[0])[0]: part.endswith("()") for part in flat.split(",")}


def mismatches(fields, table, columns, schema, present):
    names = selected(columns)
    if "*" in names:
        names.update({name: False for name in schema.get(table, {})})
    for field, kind in fields.items():
        if kind.endswith("?"):
            continue
        if field not in names:
            yield f"{table}.{field} is needed to read the answer but is not selected"
        elif not names[field] and schema.get(table, {}).get(field) and field not in present:
            yield f"{table}.{field} can be null but the type has no room for it"


def reads():
    files = {file: file.read_text() for file in sorted((local.ROOT/"Atlas").rglob("*.swift"))}
    for file, text in files.items():
        for match in CALL.finditer(text):
            table, chain = match.groups()
            chain = re.split(r"\.execute\(\)|\.value\b", chain)[0]
            select = SELECT.search(chain)
            if not select:
                continue  # a write, which the contract suites cover
            columns = re.sub(r"\\\n|\s+", "", select[1] or select[2] or "*")
            place = f"{file.relative_to(local.ROOT)}:{text[:match.start()].count(chr(10))+1}"
            if "\\" in columns:
                skipped.append(place)
                continue
            used = [(kind, name) for kind, name in FILTER.findall(chain) if kind != "or"]
            yield (place, table, columns, {n for k, n in used if k != "order"}, {n for k, n in used if k == "order"},
                   answer(text, match.start(), files), set(re.findall(r'\.not\("(\w+)", operator: \.is', chain)))


# The new stores name their columns once, next to the type of a row.
TABLE = re.compile(r'RemoteTable<([\w.]+)>\(name: "(\w+)", columns: "([^"]+)", order: "([^"]+)"(.*?)\)$', re.M | re.S)
STORED = re.compile(r'(\w+): (\[?[A-Z][\w.]*\]?\??)(?=\s*(?:=|,|$|\}))', re.M)
NAMED = re.compile(r'(\w+)(?: = "(\w+)")?')


def described(text, name):
    """The columns of a row type and whether each one can be missing, by its coding keys."""
    start = text.index("{", re.search(rf"\bstruct {name}\b", text).start())
    end = re.search(r"\n    \}\n|\}\n(?=    static|\n)", text[start:]).end() + start
    body = text[start:end]
    keys = dict((field, column or field) for line in re.findall(r"enum CodingKeys[^{]*\{(.*?)\}", body, re.S)[-1:]
                for case in re.findall(r"case (.*)", line) for field, column in NAMED.findall(case))
    fields = {}
    for line in re.findall(r"^\s*(?:struct \w+[^{]*\{ ?)?var (.*)$", re.sub(r"(?s)enum CodingKeys.*?\}", "", body), re.M):
        if "{" not in line:
            fields.update(STORED.findall(line))
    return {keys.get(name, name): kind.endswith("?") for name, kind in fields.items() if name in keys or not keys}


def tables(schema):
    """Each table of the new stores, as reads to plan, with the values its type can't hold."""
    for file in sorted((local.ROOT/"Atlas/StoresV2").rglob("*.swift")):
        text = file.read_text()
        for match in TABLE.finditer(text):
            kind, name, columns, order, rest = match.groups()
            place = f"{file.relative_to(local.ROOT)}:{text[:match.start()].count(chr(10))+1}"
            wrong = []
            chosen = selected(columns)
            for column, optional in described(text, kind.split(".")[-1]).items():
                if column not in chosen:
                    wrong.append(f"{name}.{column} is in the type but not in the column list")
                # A type for saving is never read back.
                elif not kind.endswith("Write") and not optional and schema.get(name, {}).get(column):
                    wrong.append(f"{name}.{column} can be null but the type has no room for it")
            older = re.findall(r'older: "([^"]+)"', rest)
            for option in [columns] + older:
                yield place, name, option, order, "isWriteOnly: true" in rest, wrong, bool(older) and option == columns


def ask(path, bearer):
    try:
        urlopen(Request(f"http://127.0.0.1:{local.REST}/{path}", headers={"Authorization": "Bearer "+bearer})).read()
    except HTTPError as error:
        return json.loads(error.read())["message"]


def main(live=False):
    """On a copy of the live schema a new column may be missing where the app also knows the older list."""
    problems, old, count, typed = {}, {}, 0, 0
    with local.Database() as database, local.Service(database, api=False):
        bearer = local.token(local.value("insert into auth.users (email) values ('reader@atlas.invalid') returning id"))
        schema = {}
        for row in local.value("select table_name, column_name, is_nullable from information_schema.columns "
                               "where table_schema = 'public'").splitlines():
            table, column, null = row.split("|")
            schema.setdefault(table, {})[column] = null == "YES"
        for place, table, columns, fields, sorts, decoded, present in reads():
            count += 1
            if decoded is not None:
                typed += 1
                for message in mismatches(decoded, table, columns, schema, present):
                    # An old screen keeps its own request until its replacement uses a service.
                    (old if place.startswith("Atlas/Views/") else problems).setdefault(message, []).append(place)
            read = f"{table}?select={quote(columns, safe='*,():!')}&limit=1"
            # With the whole column list, so a filter or a sort on a joined table is checked too.
            checks = [read] + [f"{read}&{quote(field, safe='>-.')}=is.null" for field in fields]
            checks += [f"{read}&order={quote(name, safe='().')}" for name in sorts]
            for path in checks:
                if (message := ask(path, bearer)) and "is.null" not in message:
                    problems.setdefault(message, []).append(place)
        for place, table, columns, order, hidden, wrong, has_older in tables(schema):
            count += 1
            typed += 1
            for message in wrong:
                problems.setdefault(message, []).append(place)
            if hidden:  # The app only adds rows to it. The contract suites do that.
                missing = [name for name in columns.split(",") if name not in schema.get(table, {})]
                for name in missing:
                    problems.setdefault(f"column {table}.{name} does not exist", []).append(place)
                continue
            sort = ",".join(part if "." in part else part+".asc" for part in order.split(","))
            message = ask(f"{table}?select={quote(columns, safe='*,():!')}&order={sort}&limit=1", bearer)
            if message and live and has_older:
                print(message, "The app then asks for the older columns", place)
            elif message:
                problems.setdefault(message, []).append(place)
    for message, places in problems.items():
        print(message, *sorted(set(places)), sep="\n    ")
    for message, places in old.items():
        print("In a screen that is still to be rebuilt,", message, *sorted(set(places)))
    for place in skipped:
        print("Not checked, the columns are built at run time", place)
    print(f"{count} reads checked, {typed} with their type, {len(problems)} problems")
    return bool(problems)


if __name__ == "__main__":
    sys.exit(main())
