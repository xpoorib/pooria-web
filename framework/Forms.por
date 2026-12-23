# Forms: describe a form once, then render it, validate it on the server and,
# in a client program, validate it in the browser with the same function.
#
#   fix signup be Forms.schema([
#     Forms.text("email", {"label": "Email", "required": true, "email": true}),
#     Forms.whole("age", {"label": "Age", "min": 18})
#   ]).
#   let r be Forms.validate(signup, WebApp.form(c)).
#   if r.ok then ... r.values["email"] ... end

use Strings.
use Collections.
use Conversion.
use Html.

type Field { name as Text, kind as Text, rules as Map[Any, Any] }
type Schema { fields as List[Any], check as Any }
type Result {
  ok as Bool,
  values as Map[Any, Any],
  errors as Map[Any, Any],
  raw as Map[Any, Any]
}
native pw_as_field(v as Any) as Field.

function rule(f as Field, name as Text, fallback as Any) as Any
  if Collections.has(f.rules, name) then
    return f.rules[name].
  end
  return fallback.
end

# Rules for every kind: label, required, hint, message, default,
# attrs (extra attributes for the control).
# text:   min, max (characters; max defaults to 1000), email, url, pattern
#         ("slug", "digits" or "username"), trim (default true), same_as
# whole, number: min, max
# choice: options [[value, label], ...]
function text(name as Text, rules as Map[Any, Any]) as Field
  return Field { name: name, kind: "text", rules: rules }.
end
function multiline(name as Text, rules as Map[Any, Any]) as Field
  return Field { name: name, kind: "multiline", rules: rules }.
end
# Never trimmed and never echoed back into the page.
function password(name as Text, rules as Map[Any, Any]) as Field
  return Field { name: name, kind: "password", rules: rules }.
end
function whole(name as Text, rules as Map[Any, Any]) as Field
  return Field { name: name, kind: "whole", rules: rules }.
end
function number(name as Text, rules as Map[Any, Any]) as Field
  return Field { name: name, kind: "number", rules: rules }.
end
function checkbox(name as Text, rules as Map[Any, Any]) as Field
  return Field { name: name, kind: "checkbox", rules: rules }.
end
function choice(name as Text, rules as Map[Any, Any]) as Field
  return Field { name: name, kind: "choice", rules: rules }.
end

function schema(fields as List[Any]) as Schema
  return Schema { fields: fields, check: nil }.
end
# check(values as Map[Any, Any], errors as Map[Any, Any]) may add errors that
# involve several fields. It runs only when every field is valid.
function also(s as Schema, check as Func) as Schema
  set s.check to check.
  return s.
end

function only(t as Text, allowed as Text) as Bool
  for ch in t do
    if not Strings.contains(allowed, ch) then
      return false.
    end
  end
  return true.
end

fix DIGITS as Text be "0123456789".
fix LOWER as Text be "abcdefghijklmnopqrstuvwxyz".

function is_email(t as Text) as Bool
  let parts be Strings.split(t, "@").
  if len(parts) != 2 or Strings.length(t) > 254 then
    return false.
  end
  let local as Text be to_text(parts[0]).
  let host as Text be Strings.lower(to_text(parts[1])).
  if local == "" or Strings.length(local) > 64 or not only(Strings.lower(local), LOWER + DIGITS + "!#$%&'*+-/=?^_`{|}~.") then
    return false.
  end
  if Strings.starts_with(local, ".") or Strings.ends_with(local, ".") or Strings.contains(t, "..") then
    return false.
  end
  if not Strings.contains(host, ".") or not only(host, LOWER + DIGITS + "-.") then
    return false.
  end
  for label in Strings.split(host, ".") do
    let l as Text be to_text(label).
    if l == "" or Strings.starts_with(l, "-") or Strings.ends_with(l, "-") then
      return false.
    end
  end
  return true.
end

# "" when valid, otherwise the message.
function pattern_error(t as Text, pattern as Text) as Text
  if pattern == "slug" then
    if only(t, LOWER + DIGITS + "-") and not Strings.starts_with(t, "-") and not Strings.ends_with(t, "-") then
      return "".
    end
    return "Use lowercase letters, digits and hyphens".
  end
  if pattern == "digits" then
    if only(t, DIGITS) then
      return "".
    end
    return "Use digits only".
  end
  if pattern == "username" then
    if only(Strings.lower(t), LOWER + DIGITS + "_") then
      return "".
    end
    return "Use letters, digits and underscores".
  end
  raise "Forms: unknown pattern '" + pattern + "'".
end

function has_control(t as Text, lines as Bool) as Bool
  for ch in t do
    let c as Int be Strings.ord(ch).
    if c == 127 or (c < 32 and not (lines and (c == 9 or c == 10 or c == 13))) then
      return true.
    end
  end
  return false.
end

function text_error(f as Field, t as Text, raw as Map[Any, Any]) as Text
  let n as Int be Strings.length(t).
  let max as Int be Conversion.expect_int(rule(f, "max", 1000)).
  if n > max then
    return "Use at most " + to_text(max) + " characters".
  end
  if n < Conversion.expect_int(rule(f, "min", 0)) then
    return "Use at least " + to_text(rule(f, "min", 0)) + " characters".
  end
  if has_control(t, f.kind == "multiline") then
    return "Remove the control characters".
  end
  if rule(f, "email", false) == true and not is_email(t) then
    return "Enter an email address like name@example.com".
  end
  if rule(f, "url", false) == true and not Strings.starts_with(t, "https://") and not Strings.starts_with(t, "http://") then
    return "Enter an address starting with https://".
  end
  if rule(f, "pattern", nil) != nil then
    let problem as Text be pattern_error(t, to_text(rule(f, "pattern", ""))).
    if problem != "" then
      return problem.
    end
  end
  if rule(f, "same_as", nil) != nil then
    let other as Text be to_text(rule(f, "same_as", "")).
    if not Collections.has(raw, other) or to_text(raw[other]) != t then
      return "The two entries do not match".
    end
  end
  return "".
end

# Convert a submitted value; JSON numbers and booleans pass through.
function number_value(f as Field, v as Any) as Any
  let kind as Text be type_of(v).
  if kind == "Int" or (kind == "Num" and f.kind == "number") then
    return v.
  end
  if kind != "Text" then
    return nil.
  end
  attempt
    let t as Text be Strings.trim(to_text(v)).
    if not only(t, DIGITS + "+-.") or Strings.length(t) > 30 then
      return nil.
    end
    if f.kind == "whole" then
      return to_int(t).
    end
    return to_num(t).
  rescue e as Error
    return nil.
  end
end

function limit_error(f as Field, v as Any) as Text
  let n as Num be to_num(to_text(v)).
  if rule(f, "min", nil) != nil and n < to_num(to_text(rule(f, "min", 0))) then
    return "Must be at least " + to_text(rule(f, "min", 0)).
  end
  if rule(f, "max", nil) != nil and n > to_num(to_text(rule(f, "max", 0))) then
    return "Must be at most " + to_text(rule(f, "max", 0)).
  end
  return "".
end

function check_field(f as Field, raw as Map[Any, Any], values as Map[Any, Any]) as Text
  let given as Any be nil.
  if Collections.has(raw, f.name) then
    set given to raw[f.name].
  end
  let kind as Text be type_of(given).
  if f.kind == "checkbox" then
    let checked as Bool be given == true or (kind == "Text" and (given == "on" or given == "true" or given == "1")).
    set values[f.name] to checked.
    if rule(f, "required", false) == true and not checked then
      return "This box must be ticked".
    end
    return "".
  end
  if kind != "Text" and kind != "Nil" and kind != "Int" and kind != "Num" then
    return "This has the wrong type".
  end
  let t as Text be "".
  if given != nil then
    set t to to_text(given).
  end
  if f.kind != "password" and rule(f, "trim", true) == true then
    set t to Strings.trim(t).
  end
  if t == "" then
    set values[f.name] to rule(f, "default", nil).
    if rule(f, "required", false) == true then
      return "This is required".
    end
    return "".
  end
  if f.kind == "whole" or f.kind == "number" then
    let n as Any be number_value(f, given).
    if n == nil then
      if f.kind == "whole" then
        return "Enter a whole number".
      end
      return "Enter a number".
    end
    set values[f.name] to n.
    return limit_error(f, n).
  end
  if kind != "Text" then
    return "This must be text".
  end
  set values[f.name] to t.
  if f.kind == "choice" then
    for o in Conversion.expect_list(rule(f, "options", [])) do
      if to_text(Conversion.expect_list(o)[0]) == t then
        return "".
      end
    end
    return "Choose one of the listed options".
  end
  return text_error(f, t, raw).
end

# Check submitted data (form fields or a JSON object). `values` holds only
# the declared fields, converted; anything else that was sent is ignored.
function validate(s as Schema, raw as Map[Any, Any]) as Result
  let values as Map[Any, Any] be {}.
  let errors as Map[Any, Any] be {}.
  for item in s.fields do
    let f be pw_as_field(item).
    let problem as Text be check_field(f, raw, values).
    if problem != "" then
      set errors[f.name] to to_text(rule(f, "message", problem)).
    end
  end
  if len(errors) == 0 and s.check != nil then
    let check as Func be Conversion.expect_func(s.check).
    check(values, errors).
  end
  return Result { ok: len(errors) == 0, values: values, errors: errors, raw: raw }.
end

# The state of a form nobody has submitted yet.
function blank(initial as Map[Any, Any]) as Result
  return Result { ok: true, values: {}, errors: {}, raw: initial }.
end

# ---- rendering --------------------------------------------------------------------

function control_attrs(f as Field, r as Result) as Map[Any, Any]
  let a as Map[Any, Any] be {"id": "f-" + f.name, "name": f.name}.
  if rule(f, "required", false) == true then
    set a["required"] to true.
  end
  if Collections.has(r.errors, f.name) then
    set a["aria-invalid"] to "true".
    set a["aria-describedby"] to "e-" + f.name.
  else if rule(f, "hint", nil) != nil then
    set a["aria-describedby"] to "h-" + f.name.
  end
  let extra as Map[Any, Any] be Conversion.expect_map(rule(f, "attrs", {})).
  for k in extra do
    set a[k] to extra[k].
  end
  return a.
end

function current(f as Field, r as Result) as Text
  if Collections.has(r.raw, f.name) and r.raw[f.name] != nil then
    return to_text(r.raw[f.name]).
  end
  if rule(f, "default", nil) != nil then
    return to_text(rule(f, "default", "")).
  end
  return "".
end

function control(f as Field, r as Result) as Node
  let a be control_attrs(f, r).
  if f.kind == "multiline" then
    set a["maxlength"] to rule(f, "max", 1000).
    # a parser drops the first newline after <textarea>
    return Html.el("textarea", a, ["\n" + current(f, r)]).
  end
  if f.kind == "choice" then
    let kids as List[Any] be [].
    let now as Text be current(f, r).
    for o in Conversion.expect_list(rule(f, "options", [])) do
      let pair as List[Any] be Conversion.expect_list(o).
      Collections.push(kids, Html.el("option", {"value": pair[0], "selected": to_text(pair[0]) == now}, [to_text(pair[1])])).
    end
    return Html.el("select", a, kids).
  end
  if f.kind == "checkbox" then
    set a["type"] to "checkbox".
    let now as Text be current(f, r).
    set a["checked"] to now == "on" or now == "true" or now == "1".
    return Html.field(a).
  end
  if f.kind == "whole" or f.kind == "number" then
    set a["type"] to "number".
    set a["value"] to current(f, r).
    set a["min"] to rule(f, "min", nil).
    set a["max"] to rule(f, "max", nil).
    if f.kind == "number" then
      set a["step"] to "any".
    end
    return Html.field(a).
  end
  set a["maxlength"] to rule(f, "max", 1000).
  if f.kind == "password" then
    set a["type"] to "password".
    if not Collections.has(a, "autocomplete") then
      set a["autocomplete"] to "current-password".
    end
    return Html.field(a).
  end
  set a["type"] to "text".
  if rule(f, "email", false) == true then
    set a["type"] to "email".
    set a["autocomplete"] to "email".
  end
  set a["value"] to current(f, r).
  return Html.field(a).
end

function row(f as Field, r as Result) as Node
  let label as Node be Html.label({"for": "f-" + f.name}, [to_text(rule(f, "label", Strings.capitalize(f.name)))]).
  let notes as List[Any] be [].
  if Collections.has(r.errors, f.name) then
    Collections.push(notes, Html.p({"class": "field-error", "id": "e-" + f.name}, [to_text(r.errors[f.name])])).
  else if rule(f, "hint", nil) != nil then
    Collections.push(notes, Html.p({"class": "field-hint", "id": "h-" + f.name}, [to_text(rule(f, "hint", ""))])).
  end
  if f.kind == "checkbox" then
    return Html.div({"class": "field field-checkbox"}, [control(f, r), label, notes]).
  end
  return Html.div({"class": "field"}, [label, control(f, r), notes]).
end

# Labelled controls for every field, with current values and errors.
function fields(s as Schema, r as Result) as List[Any]
  let out as List[Any] be [].
  for item in s.fields do
    Collections.push(out, row(pw_as_field(item), r)).
  end
  return out.
end
