# Database: what a web application needs around PooriaDB, the SQL engine
# (https://github.com/xpoorib/pooria-db): migrations, one-row lookups and a
# session store. Queries themselves go through the PooriaDB module.

use Strings.
use Collections.
use Conversion.
use JSON.
use Files.
use Time.
use PooriaDB.
use WebApp.

# Open (creating it if needed) and bring the schema up to date. Each migration
# is [name, sql] or [name, [sql, sql, ...]] and runs once, in order, in a
# transaction. Never edit one that has been released; add another.
function open(path as Text, migrations as List[Any]) as Int
  let db as Int be PooriaDB.open(path).
  migrate(db, migrations).
  return db.
end

function migrate(db as Int, migrations as List[Any]) as Int
  PooriaDB.execute(db, "CREATE TABLE IF NOT EXISTS pw_migrations (name TEXT PRIMARY KEY, applied_at INT)", []).
  let applied as Int be 0.
  for item in migrations do
    let step as List[Any] be Conversion.expect_list(item).
    let name as Text be to_text(step[0]).
    if len(PooriaDB.query(db, "SELECT name FROM pw_migrations WHERE name = ?", [name])) == 0 then
      let sqls as List[Any] be [step[1]].
      if type_of(step[1]) == "List" then
        set sqls to Conversion.expect_list(step[1]).
      end
      PooriaDB.transaction(db, function() as Any
        for sql in sqls do
          PooriaDB.execute(db, to_text(sql), []).
        end
        PooriaDB.execute(db, "INSERT INTO pw_migrations (name, applied_at) VALUES (?, ?)", [name, Time.now()]).
        return nil.
      end).
      set applied to applied + 1.
    end
  end
  return applied.
end

# The first row, or nil.
function first(db as Int, sql as Text, params as List[Any]) as Any
  let rows be PooriaDB.query(db, sql, params).
  if len(rows) == 0 then
    return nil.
  end
  return rows[0].
end

# The first row, or a 404 for the visitor.
function first_or_404(db as Int, sql as Text, params as List[Any]) as Map[Any, Any]
  let row as Any be first(db, sql, params).
  if row == nil then
    WebApp.abort(404, "Not found").
  end
  return Conversion.expect_map(row).
end

# The single value of a one-column query such as SELECT COUNT(*); nil when
# there is no row.
function scalar(db as Int, sql as Text, params as List[Any]) as Any
  let row as Any be first(db, sql, params).
  if row == nil then
    return nil.
  end
  let values be Collections.values(Conversion.expect_map(row)).
  if len(values) != 1 then
    raise "Database: scalar expects a query with one column".
  end
  return values[0].
end

# INSERT from a map of column values; returns nothing. Column names come from
# your code, never from a request, and are checked anyway.
function insert(db as Int, table as Text, row as Map[Any, Any]) as Void
  let names as List[Any] be Collections.sort(Collections.keys(row)).
  let marks as List[Any] be [].
  let values as List[Any] be [].
  for n in Collections.concat(names, [table]) do
    if not identifier(to_text(n)) then
      raise "Database: '" + to_text(n) + "' is not a valid name".
    end
  end
  for n in names do
    Collections.push(marks, "?").
    Collections.push(values, row[n]).
  end
  PooriaDB.execute(db, "INSERT INTO " + table + " (" + Strings.join(names, ", ") + ") VALUES (" + Strings.join(marks, ", ") + ")", values).
end
function identifier(t as Text) as Bool
  for ch in Strings.lower(t) do
    if not Strings.contains("abcdefghijklmnopqrstuvwxyz0123456789_", ch) then
      return false.
    end
  end
  return t != "" and not Strings.contains("0123456789", Strings.slice(t, 0, 1)).
end

# A new id above every existing one. Safe because one process owns the file
# and handles one request at a time.
function next_id(db as Int, table as Text) as Int
  if not identifier(table) then
    raise "Database: '" + table + "' is not a valid name".
  end
  let top as Any be scalar(db, "SELECT id FROM " + table + " ORDER BY id DESC LIMIT 1", []).
  if top == nil then
    return 1.
  end
  return Conversion.expect_int(top) + 1.
end

# Sessions that survive restarts: WebApp.use_sessions(app, Database.sessions(db)).
function sessions(db as Int) as SessionStore
  PooriaDB.execute(db, "CREATE TABLE IF NOT EXISTS pw_sessions (id TEXT PRIMARY KEY, data TEXT, expires INT)", []).
  let next_sweep as Int be 0.
  return SessionStore {
    load: function(key as Text) as Any
      return first(db, "SELECT data, expires FROM pw_sessions WHERE id = ?", [key]).
    end,
    save: function(key as Text, data as Map[Any, Any], expires as Int) as Void
      if Time.now() > next_sweep then
        set next_sweep to Time.now() + 600000.
        PooriaDB.execute(db, "DELETE FROM pw_sessions WHERE expires < ?", [Time.now()]).
      end
      if first(db, "SELECT id FROM pw_sessions WHERE id = ?", [key]) == nil then
        PooriaDB.execute(db, "INSERT INTO pw_sessions (id, data, expires) VALUES (?, ?, ?)", [key, JSON.stringify(data), expires]).
      else
        PooriaDB.execute(db, "UPDATE pw_sessions SET data = ?, expires = ? WHERE id = ?", [JSON.stringify(data), expires, key]).
      end
    end,
    remove: function(key as Text) as Void
      PooriaDB.execute(db, "DELETE FROM pw_sessions WHERE id = ?", [key]).
    end
  }.
end
