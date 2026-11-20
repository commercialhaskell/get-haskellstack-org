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
subset. A running server keeps serving the rules it already has, and logs the
error; a starting server exits with it.

Supported:

- One rule per line: `source destination [status]`, with fields separated by
  whitespace.
- Blank lines, and lines whose first non-space character is `#`.
- A source that is a path starting with `/`. It matches the request path
  exactly: case-sensitively, with no trailing-slash normalization, and
  against the raw, still percent-encoded path.
- A source ending in a single `*`, which matches any path that starts with
  the part before the `*`. The destination can use `:splat` for whatever the
  `*` matched.
- A destination that is an absolute URL or a path on this site.
- Status 301, 302, 303, 307 or 308. The default is 302.

The request's query string is appended to the destination. When several rules
match a request, the first one in the file applies, so put specific rules
before the wildcard rules that would also match them.

Rejected, with the error the server reports. Each error is prefixed with
`line N: `.

| Cloudflare feature | Example | Error |
| --- | --- | --- |
| Placeholders | `/movies/:title /media/:title` | `placeholders like :title are not supported` |
| A splat anywhere but the end of the source | `/a/*/b /c/:splat` | `* is only supported at the end of the source path` |
| More than one splat | `/a/*/* /b/:splat` | `* is only supported at the end of the source path` |
| `:splat` with no splat in the source | `/a /b/:splat` | `:splat in the target needs a * in the source` |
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
systemd's `LoadCredential` provides it. `POST /_refresh` reloads the rules:
unsigned from the same host, or signed as a GitHub webhook delivery from
anywhere else.
