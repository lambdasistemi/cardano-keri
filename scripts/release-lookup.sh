# The one implementation of "is this commit a published release", for the checks that read the pins of this repository (check-singular-release.sh,
# check-release-pinned-upstreams.sh). It is sourced, not run; the caller defines `fail <message>` (print it and stop the caller) and has `git`, `curl`, `jq` and `awk`.
#
# A release is a tag of a shape the caller names (an extended regular expression: `v[0-9]+\.[0-9]+\.[0-9]+` for Singular, which has three components; an optional fourth for
# the other upstreams) that has a published GitHub release (not a draft, not a pre-release): the Releases API, not the tag alone, because a release workflow may push the tag
# first and create the release in a later job, so a tag whose bundle job failed has no release.

# shellcheck source=curl-with-token.sh
source "$(dirname "${BASH_SOURCE[0]}")/curl-with-token.sh"

# release_commits <repository> <tag shape> : the commit each tag of a repository whose name is of the shape names, as "<commit> <tag>", one per line.
release_commits() {
  local refs
  refs=$(git ls-remote --tags "$1") || fail "the tags of $1 cannot be read"
  # An annotated tag is listed twice: the tag object, and its commit under `<tag>^{}`. The commit is the one that counts.
  SHAPE=$2 awk '
    $2 ~ ("^refs/tags/" ENVIRON["SHAPE"] "(\\^\\{\\})?$") {
      name = $2; sub(/^refs\/tags\//, "", name); peeled = (name ~ /\^\{\}$/); sub(/\^\{\}$/, "", name)
      if (peeled) commit[name] = $1; else if (!(name in commit)) commit[name] = $1
    }
    END { for (name in commit) print commit[name], name }
  ' <<<"$refs" | LC_ALL=C sort -k2,2V
}

# published_release <api> <tag> : whether the Releases API has a published release (not a draft, not a pre-release) for the tag. Returns 1 for "no such release" (HTTP 404, or
# a missing file) and stops the check for any other answer (a rate limit, a server error, no connection, and an answer that is not the release of that tag: truncated or empty
# JSON, an object without a tag name or without a true or false draft and pre-release flag, another tag's release).
published_release() {
  local api=$1 tag=$2 body status code=0
  body=$(mktemp)
  status=$(curl_with_token GITHUB_TOKEN --silent --show-error --location --max-time 60 -H "Accept: application/vnd.github+json" ${NIX_SSL_CERT_FILE:+--cacert "$NIX_SSL_CERT_FILE"} -w '%{http_code}' -o "$body" "$api/releases/tags/$tag") || code=$?
  if [[ $code -eq 37 || $status == 404 ]]; then rm -f "$body"; return 1; fi
  [[ $code -eq 0 ]] || { rm -f "$body"; fail "the release of the tag $tag cannot be read from $api (curl exit $code)"; }
  # 200 from the API; 000 is what curl reports for a file: URL
  [[ $status == 200 || $status == 000 ]] || { rm -f "$body"; fail "the release of the tag $tag cannot be read from $api (it answered $status)"; }
  jq -e --arg tag "$tag" '.tag_name == $tag and (.draft | type) == "boolean" and (.prerelease | type) == "boolean"' "$body" > /dev/null 2>&1 || { rm -f "$body"; fail "the release of the tag $tag cannot be read from $api (the answer is not the release of that tag: it needs the tag name and a draft and a pre-release flag that are true or false)"; }
  code=0
  jq -e '.draft == false and .prerelease == false' "$body" > /dev/null || code=1
  rm -f "$body"
  return $code
}
