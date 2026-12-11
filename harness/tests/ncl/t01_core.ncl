; Core language: arrays, arithmetic, reductions, strings, missing values.
load "$NCL_TEST_DIR/assert.ncl"
begin
  x = fspan(0., 10., 11)
  check(dimsizes(x) .eq. 11, "fspan length")
  check_close(sum(x), 55., 1e-5, "sum")
  check_close(avg(x), 5., 1e-6, "avg")

  a = onedtond(ispan(1, 12, 1), (/3, 4/))
  check(all(dimsizes(a) .eq. (/3, 4/)), "onedtond shape")
  check_close(dim_sum_n(a, 0), (/15, 18, 21, 24/), 0, "dim_sum_n")
  check_close(a(2, ::-1), (/12, 11, 10, 9/), 0, "reverse subscripting")

  m = (/(/2., 0./), (/0., 4./)/)
  check_close(m # m, (/(/4., 0./), (/0., 16./)/), 1e-6, "matrix multiply (#)")

  s = "Hello, NCL"
  check(str_upper(s) .eq. "HELLO, NCL", "str_upper")
  parts = str_split(s, ",")
  check(dimsizes(parts) .eq. 2, "str_split count")
  check(str_strip(parts(1)) .eq. "NCL", "str_split/str_strip")
  check(sprintf("%5.2f", 3.14159) .eq. " 3.14", "sprintf")

  y = where(x .gt. 5, x, 0)
  check_close(sum(y), 40., 1e-6, "where")

  q = (/1., -999., 3./)
  q@_FillValue = -999.
  check(num(ismissing(q)) .eq. 1, "missing value detection")
  check_close(avg(q), 2., 1e-6, "avg ignores _FillValue")

  ; named dimensions and coordinate subscripting
  t = fspan(0., 1., 5)
  t!0 = "lat"
  t&lat = (/-60., -30., 0., 30., 60./)
  check_close(t({0.}), 0.5, 1e-6, "coordinate subscripting")

  print("TEST_OK")
end
