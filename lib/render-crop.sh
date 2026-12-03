# SPDX-License-Identifier: MIT
#
# Optional crop for the desktop render (the .mp4 and .gif that bin/render-webm.sh
# makes from the raw .mov). Sourced by bin/record.sh; see lib/render-crop.test.mjs
# for the contract.
#
# Spec field: desktop.render.crop, an object of insets (any of left, top, right,
# bottom; a missing key is 0). Each value is either an integer number of pixels of
# the captured frame, or a percent string of that frame's width (left, right) or
# height (top, bottom): "22%", "1.5%". The README Desktop GIFs use {"left": "22%"} to
# drop the sidebar, which lists the account's recent chats and name. The raw .mov
# is never cropped.
#
# render_crop_filter <spec.json> prints an ffmpeg `crop=` filter, or nothing when
# the spec asks for no crop. A malformed crop prints a message on stderr and
# returns 2. Sizes and offsets are forced even so the yuv420p mp4 accepts them.

render_crop_filter() {
  local spec="$1" out
  out="$(jq -r '
    def term($v; $dim):
      if ($v | type) == "number" then
        (if $v >= 0 and $v == ($v | floor) then {px: $v} else error("must be a whole number of pixels or a percent string like \"22%\"") end)
      elif ($v | type) == "string" and ($v | test("^[0-9]+(\\.[0-9]+)?%$")) then
        ($v | rtrimstr("%") | tonumber) as $p
        | (if $p < 100 then {pct: $p} else error("percent must be under 100") end)
      else error("must be a whole number of pixels or a percent string like \"22%\"") end;

    def axis($lo; $hi; $dim; $lname; $hname):
      [ [$lname, $lo], [$hname, $hi] ][]
      | . as [$k, $v]
      | ((try term($v; $dim) catch error("desktop.render.crop.\($k): \(.)")))
      | {k: $k, t: .}
      | select((.t.px // .t.pct // 0) != 0);

    def expr($t; $dim):
      if $t.px != null then "\($t.px)" else "\($dim)*\($t.pct)/100" end;

    def even($e): "trunc((\($e))/2)*2";

    try (
      (.desktop.render // {}) as $render
      | (if ($render | type) == "object" then . else error("desktop.render must be an object") end)
      | ($render.crop // {}) as $crop
      | (if ($crop | type) == "object" then . else error("desktop.render.crop must be an object") end)
      | ($crop | keys - ["left", "top", "right", "bottom"]) as $unknown
      | (if ($unknown | length) > 0
         then error("desktop.render.crop: unknown key \"\($unknown[0])\" (allowed: left, top, right, bottom)")
         else . end)
      | ( [ axis($crop.left // 0; $crop.right // 0; "iw"; "left"; "right") ] ) as $h
      | ( [ axis($crop.top // 0; $crop.bottom // 0; "ih"; "top"; "bottom") ] ) as $v
      | ( ($h | map(.t.pct // 0) | add // 0) as $hp
          | (if $hp >= 100 then error("desktop.render.crop: left and right percentages total \($hp), must be under 100") else . end) ) as $_h
      | ( ($v | map(.t.pct // 0) | add // 0) as $vp
          | (if $vp >= 100 then error("desktop.render.crop: top and bottom percentages total \($vp), must be under 100") else . end) ) as $_v
      | if ($h | length) == 0 and ($v | length) == 0 then ""
        else
          (if ($h | length) == 0 then "iw"
           else even("iw-" + ($h | map(expr(.t; "iw")) | join("-"))) end) as $w
          | (if ($v | length) == 0 then "ih"
             else even("ih-" + ($v | map(expr(.t; "ih")) | join("-"))) end) as $hh
          | (($h | map(select(.k == "left")) | .[0]) // null) as $l
          | (($v | map(select(.k == "top")) | .[0]) // null) as $t
          | (if $l == null then "0" else even(expr($l.t; "iw")) end) as $x
          | (if $t == null then "0" else even(expr($t.t; "ih")) end) as $y
          | "crop=w=\($w):h=\($hh):x=\($x):y=\($y)"
        end
    ) catch ("ERR:" + (if type == "string" then . else tojson end))
  ' "$spec")" || { echo "render-crop: could not read $spec" >&2; return 2; }
  if [[ "$out" == ERR:* ]]; then
    echo "render-crop: ${out#ERR:}" >&2
    return 2
  fi
  printf '%s' "$out"
}
