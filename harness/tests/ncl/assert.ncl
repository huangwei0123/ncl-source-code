;
; Tiny assertion helpers shared by the harness NCL tests.
; A failed check prints "FAIL: ..." and exits NCL with status 1.
; Every test script must print "TEST_OK" as its last action.
;
undef("check")
procedure check(cond:logical, msg:string)
begin
  if (any(ismissing(cond)) .or. .not. all(cond)) then
    print("FAIL: " + msg)
    status_exit(1)
  end if
  print("ok:   " + msg)
end

undef("check_close")
procedure check_close(a:numeric, b:numeric, tol:numeric, msg:string)
local d
begin
  d = max(abs(todouble(a) - todouble(b)))
  check(d .le. tol, msg + "  (max|diff|=" + d + ", tol=" + tol + ")")
end

undef("file_size")
function file_size(path:string)
local s
begin
  s = systemfunc("stat -c %s " + path + " 2>/dev/null")
  if (ismissing(s(0)) .or. s(0) .eq. "") then
    return(0)
  end if
  return(toint(s(0)))
end

undef("data_path")
function data_path(rel:string)
begin
  return(ncargpath("data") + "/" + rel)
end
