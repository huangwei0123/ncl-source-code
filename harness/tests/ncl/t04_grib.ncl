; GRIB1 and GRIB2 readers (GRIB2 goes through bundled g2clib + JasPer/PNG).
load "$NCL_TEST_DIR/assert.ncl"

undef("check_grib")
procedure check_grib(rel:string)
local path, f, v, x, nv
begin
  path = data_path(rel)
  check(fileexists(path), rel + ": file installed")
  f = addfile(path, "r")
  check(.not. ismissing(f), rel + ": addfile succeeded")
  v = getfilevarnames(f)
  nv = dimsizes(v)
  check(nv .gt. 0 .and. .not. any(ismissing(v)), rel + ": " + nv + " variables")
  x = f->$v(0)$
  check(.not. all(ismissing(x)), rel + ": " + v(0) + " has non-missing data")
end

begin
  ; Sample files installed by NCL into $NCARG_ROOT/lib/ncarg/data/grb
  check_grib("grb/ced1.lf00.t00z.eta.grb")                 ; GRIB1
  check_grib("grb/fh.0012_tl.press_gr.awp211.grb2")        ; GRIB2
  check_grib("grb/wafsgfs_L_t06z_intdsk60.grib2")          ; GRIB2
  check_grib("grb/MET9_IR108_cosmode_0909210000.grb2")     ; GRIB2
  print("TEST_OK")
end
