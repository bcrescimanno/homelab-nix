# Printing — driverless (IPP Everywhere / AirPrint), on every desktop.
#
# The house printer is a Brother MFC-J995DW on the main LAN, advertised over
# mDNS as _ipp._tcp. CUPS turns any such advertisement into a temporary queue
# on demand, building its options (paper sizes, duplex, colour, quality) from
# the printer's own attributes, so no driver, PPD or declared queue is needed:
# it shows up in every print dialog and in Plasma's printer settings
# (print-manager, which the plasma6 module adds whenever printing is on).
#
# Deliberately NOT hardware.printers.ensurePrinters: with model "everywhere"
# lpadmin must reach the printer when it runs, so on celes away from home the
# ensure-printers unit would fail at every boot. The temporary queue simply
# appears when the printer is reachable.
#
# Avahi is what finds it (and nssmdns4 resolves its BRW….local name); the
# module opens UDP 5353 itself. mDNS does not cross VLANs — the printer must
# stay on the main LAN for this to work.
{
  services.printing.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };
}
