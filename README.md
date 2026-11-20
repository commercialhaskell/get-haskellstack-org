# get.haskellstack.org

This repository holds the redirect rules for get.haskellstack.org, in
`_redirects`, and a small Haskell server that serves them. The server reloads
the rules whenever `main` changes.

## Updating the redirects

At release time, edit `_redirects` and push to `main`. CI runs `stack test`,
which includes a test that parses the committed `_redirects`, so an edit the
server can't parse fails the pull request. Run `stack test` to do the same
check locally. The server picks up the new rules within seconds of the push.

## Supported `_redirects` syntax

The file uses a subset of
[Cloudflare Pages' `_redirects` format](https://developers.cloudflare.com/pages/configuration/redirects/).
The server rejects the whole file if any line uses something outside this
subset, and reports every such line. A running server keeps serving the rules
it already has, and logs the errors; a starting server exits with them.

Supported:

- One rule per line: `source destination [status]`, with fields separated by
  whitespace.
- Blank lines, and lines whose first non-space character is `#`.
- A source that is a path starting with `/`. It matches the request path
  exactly: case-sensitively, with no trailing-slash normalization, and
  against the raw, still percent-encoded path.
- Placeholders in the source: a colon, then a letter, then any letters,
  digits and underscores (`:[A-Za-z]\w*`), anywhere in the path. A
  placeholder matches one or more characters other than `/`, and each name
  may appear only once in a source. The destination can use the same name
  for what it matched: `/movies/:title /media/:title`.
- At most one `*` in the source, anywhere in the path. It matches any
  characters, `/` included, possibly none. The destination can use `:splat`
  for what it matched.
- When a source could match a path in more than one way, each placeholder
  and the `*` match as much as they can, from left to right.
- A destination that is an absolute URL or a path on this site.
- Status 301, 302, 303, 307 or 308. The default is 302.

The request's query string is appended to the destination. When several rules
match a request, the first one in the file applies, so put specific rules
before the wildcard rules that would also match them.

Rejected, with the error the server reports. Each error is prefixed with
`line N: `.

| Cloudflare feature | Example | Error |
| --- | --- | --- |
| More than one splat | `/a/*/* /b/:splat` | `the source may have at most one *` |
| A placeholder name used twice in the source | `/:a/:a /b/:a` | `the source defines :a more than once` |
| A destination placeholder the source doesn't define | `/a /b/:splat` | `the target uses :splat, which the source does not define` |
| Query strings in the destination | `/querystrings /?query=string 301` | `the target may not have a query string` |
| Proxying (status 200) | `/blog/* /news/:splat 200` | `status must be one of 301, 302, 303, 307, 308; found 200` |
| Rewrites with other statuses, such as 404 | `/blog/* /blog/404.html 404` | `status must be one of 301, 302, 303, 307, 308; found 404` |
| Domain-level redirects, or any source that isn't a path | `workers.example.com/* workers.example.com/blog/:splat 301` | `source path must start with /` |
| Query-parameter matching | `/shop id=:id /blog/:id 301` | `expected 2 or 3 fields, found 4` |
| Redirects by country, language or cookie | `/ /us 302 Country=us` | `expected 2 or 3 fields, found 4` |

Cloudflare ignores a line that doesn't have the `source destination [code]`
shape. The server rejects it instead, with `expected 2 or 3 fields, found N`.

Not enforced: Cloudflare's limits of 2,000 static and 100 dynamic rules per
file, and 1,000 characters per rule. The server accepts files past these
limits, so keep within them while Cloudflare Pages still serves the site.

## Building and running

```
stack build
stack test
PORT=8080 CREDENTIALS_DIRECTORY=/path/to/credentials stack run get-haskellstack-org
```

The server listens on 127.0.0.1, on the port given by `PORT`. It reads the
GitHub webhook secret from `$CREDENTIALS_DIRECTORY/webhook-secret`, as
systemd's `LoadCredential` provides it. It serves `_redirects` from the
GitHub repository `REDIRECTS_REPOSITORY` (`owner/name`, by default
`commercialhaskell/get-haskellstack-org`) at the ref `REDIRECTS_REF` (a full
ref name, by default `refs/heads/main`). `POST /_refresh` reloads the rules:
unsigned from the same host, or signed as a GitHub webhook delivery from
anywhere else.
