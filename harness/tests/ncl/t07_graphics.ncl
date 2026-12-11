; Graphics: HLU + gsn_csm on every non-interactive driver (cairo PNG/PDF/PS, NCGM).
load "$NCL_TEST_DIR/assert.ncl"
begin
  nlat = 73
  nlon = 144
  lat = fspan(-90., 90., nlat)
  lon = fspan(0., 357.5, nlon)
  lat@units = "degrees_north"
  lon@units = "degrees_east"
  d2r = 3.14159265/180.
  z = new((/nlat, nlon/), float)
  do j = 0, nlat-1
    z(j, :) = tofloat(cos(2*lat(j)*d2r) * sin(3*lon*d2r))
  end do
  z!0 = "lat"
  z!1 = "lon"
  z&lat = lat
  z&lon = lon
  z@long_name = "harness field"
  z@units = "1"

  types = (/"png", "pdf", "ps", "ncgm"/)
  do i = 0, dimsizes(types)-1
    base = "t07_contour_" + types(i)
    system("rm -f " + base + ".*")
    wks = gsn_open_wks(types(i), base)
    res = True
    res@cnFillOn = True
    res@cnLinesOn = False
    res@tiMainString = "NCL harness: " + types(i)
    plot = gsn_csm_contour_map(wks, z, res)
    delete([/wks, plot, res/])

    fname = base + "." + types(i)
    sz = file_size(fname)
    check(sz .gt. 2000, types(i) + ": " + fname + " written (" + sz + " bytes)")
  end do

  magic = systemfunc("file -b t07_contour_png.png")
  check(isStrSubset(magic(0), "PNG image data"), "png: valid PNG (" + magic(0) + ")")
  magic = systemfunc("file -b t07_contour_pdf.pdf")
  check(isStrSubset(magic(0), "PDF document"), "pdf: valid PDF")

  ; XY plot to PNG
  wks = gsn_open_wks("png", "t07_xy")
  plot = gsn_csm_xy(wks, lon, z(36, :), False)
  delete([/wks, plot/])
  check(file_size("t07_xy.png") .gt. 2000, "xy plot written")

  print("TEST_OK")
end
