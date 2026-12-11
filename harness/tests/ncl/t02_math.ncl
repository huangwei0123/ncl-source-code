; Numerical library: nfp wrappers, BLAS/LAPACK, FFTPACK, ngmath, udunits2, GSL (EEMD).
load "$NCL_TEST_DIR/assert.ncl"
begin
  ; --- interpolation / regression (nfp) ---
  xi = (/0., 1., 2., 3./)
  fi = 2*xi + 1
  fo = linint1(xi, fi, False, (/0.5, 2.5/), 0)
  check_close(fo, (/2., 6./), 1e-5, "linint1")

  rc = regline(xi, fi)
  check_close(rc, 2., 1e-5, "regline slope")
  check_close(rc@yintercept, 1., 1e-5, "regline intercept")

  ; --- FFT round trip (fftpack) ---
  n   = 64
  t   = fspan(0., 2*3.14159265, n)
  sig = sin(3*t) + 0.5*cos(7*t)
  cf  = ezfftf(sig)
  back = ezfftb(cf, cf@xbar)
  check_close(back, sig, 1e-4, "ezfftf/ezfftb round trip")

  ; --- LAPACK ---
  A = (/(/4.d, 1.d/), (/2.d, 3.d/)/)
  Ainv = inverse_matrix(A)
  check_close(A # Ainv, (/(/1.d, 0.d/), (/0.d, 1.d/)/), 1e-10, "inverse_matrix (LAPACK)")

  ; --- great circle distance (km) ---
  d = gc_latlon(0., 0., 0., 90., 2, 4)
  check_close(d, 10007.5, 15., "gc_latlon quarter meridian (km)")

  ; --- ngmath natural-neighbour gridding ---
  xin = (/0., 1., 0., 1., 0.5, 0.2, 0.8/)
  yin = (/0., 0., 1., 1., 0.5, 0.7, 0.3/)
  zin = xin + yin
  zo  = natgrid(xin, yin, zin, (/0.25, 0.5, 0.75/), (/0.25, 0.5, 0.75/))
  check(all(dimsizes(zo) .eq. (/3, 3/)), "natgrid output shape")
  check_close(zo(1, 1), 1.0, 1e-3, "natgrid reproduces data point")

  ; --- calendars: calcalcs (cd_*) and udunits2 (ut_*) ---
  time = 36.d
  time@units = "hours since 2000-01-01 00:00:00"
  c = cd_calendar(time, 0)
  check(c(0,0) .eq. 2000 .and. c(0,1) .eq. 1 .and. c(0,2) .eq. 2 .and. c(0,3) .eq. 12, "cd_calendar")
  u = ut_calendar(time, -3)
  check(u(0) .eq. 2000010212, "ut_calendar yyyymmddhh (udunits2)")

  ; --- EEMD (GSL). ensemble_size=1, noise=0 -> plain EMD: IMFs sum to signal ---
  nn = 256
  tt = fspan(0., 8*3.14159265, nn)
  xs = sin(tt) + 0.3*sin(9*tt) + 0.01*tt
  imfs = eemd(xs, 4, 1, 0., False, 0)
  check(all(dimsizes(imfs) .eq. (/4, nn/)), "eemd output shape")
  check_close(dim_sum_n(imfs, 0), xs, 1e-4, "EMD components sum to signal")

  print("TEST_OK")
end
