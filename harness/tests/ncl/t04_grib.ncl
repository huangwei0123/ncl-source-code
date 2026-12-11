; GRIB1 and GRIB2 readers (GRIB2 goes through bundled g2clib + JasPer/PNG).
load "$NCL_TEST_DIR/assert.ncl"

undef("check_grib")
procedure check_grib(rel:string)
local f, v, x, nv
begin
  f = addfile(data_path(rel), "r")
  v = getfilevarnames(f)
  nv = dimsizes(v)
  check(nv .gt. 0, rel + ": " + nv + " variables")
  ; read the largest-rank variable and make sure it holds real numbers
  x = f->$v(0)$
  check(.not. all(ismissing(x)), rel + ": " + v(0) + " has non-missing data")
end

begin
  check_grib("grb/ced1.lf00.t00z.eta.grb")                 ; GRIB1
  check_grib("grb/fh.0012_tl.press_gr.awp211.grb2")        ; GRIB2
  check_grib("grb/wafsgfs_L_t06z_intdsk60.grib2")          ; GRIB2
  check_grib("grb/MET9_IR108_cosmode_0909210000.grb2")     ; GRIB2
  check_grib("grb/200711210135_NCV_CEILING_A.grb2")        ; GRIB2
  print("TEST_OK")
end
