# Uploads: check a file by its content, store it under a random name.

use Strings.
use Collections.
use Conversion.
use Files.
use WebApp.
use PwNative.

# type -> [extension, [accepted leading bytes in hex]]. SVG and HTML are
# absent on purpose: served from your site they could run scripts.
fix KINDS as Map[Any, Any] be {
  "image/png": ["png", ["89504e470d0a1a0a"]],
  "image/jpeg": ["jpg", ["ffd8ff"]],
  "image/gif": ["gif", ["474946383761", "474946383961"]],
  "image/webp": ["webp", ["52494646"]],
  "application/pdf": ["pdf", ["255044462d"]],
  "application/zip": ["zip", ["504b0304", "504b0506"]],
  "text/plain": ["txt", []]
}.

type Stored { path as Text, name as Text, media as Text, size as Int, original as Text }

function find(c as Context, field as Text) as Any
  for item in WebApp.files(c) do
    if WebApp.pw_as_upload(item).field == field then
      return item.
    end
  end
  return nil.
end

function matches(file as Upload, media as Text) as Bool
  if media == "text/plain" then
    attempt
      let body as Text be PwNative.pw_body_text(file.request, file.offset, file.size).
      return not Strings.contains(body, Strings.chr(0)).
    rescue e as Error
      return false.
    end
  end
  let size as Int be file.size.
  if size > 16 then
    set size to 16.
  end
  let head as Text be PwNative.pw_body_hex(file.request, file.offset, size).
  for magic in Conversion.expect_list(Conversion.expect_list(KINDS[media])[1]) do
    if Strings.starts_with(head, to_text(magic)) then
      return media != "image/webp" or Strings.slice(head, 16, 24) == "57454250".
    end
  end
  return false.
end

# The detected type among `types`, or "" when the content matches none. The
# browser's claimed type and the file name are never trusted.
function detect(file as Upload, types as List[Any]) as Text
  for t in types do
    if not Collections.has(KINDS, t) then
      raise "Uploads: unsupported type '" + to_text(t) + "'".
    end
    if matches(file, to_text(t)) then
      return to_text(t).
    end
  end
  return "".
end

# Store the file sent as `field` in `dir`. Aborts with 422, 413 or 415 when it
# is missing, larger than max_bytes, or not one of `types`. Keep `dir` outside
# folders served with WebApp.static unless every visitor may read the files.
function save(c as Context, field as Text, dir as Text, max_bytes as Int, types as List[Any]) as Stored
  let item as Any be find(c, field).
  if item == nil then
    WebApp.abort(422, "Choose a file to upload").
  end
  let file be WebApp.pw_as_upload(item).
  if file.size == 0 then
    WebApp.abort(422, "The file is empty").
  end
  if file.size > max_bytes then
    WebApp.abort(413, "The file is larger than " + to_text(max_bytes / 1024) + " KB").
  end
  let media as Text be detect(file, types).
  if media == "" then
    WebApp.abort(415, "This type of file is not accepted").
  end
  PwNative.pw_mkdirs(dir).
  let name as Text be PwNative.pw_random_token(16) + "." + to_text(Conversion.expect_list(KINDS[media])[0]).
  let path as Text be Files.join(dir, name).
  PwNative.pw_body_save(file.request, file.offset, file.size, path).
  return Stored { path: path, name: name, media: media, size: file.size, original: file.filename }.
end
