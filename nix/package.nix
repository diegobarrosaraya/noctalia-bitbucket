{ lib, stdenvNoCC }:
stdenvNoCC.mkDerivation {
  pname = "noctalia-bitbucket";
  # One version, kept in the manifest.
  inherit ((lib.importTOML ../bitbucket/plugin.toml)) version;
  src = ../bitbucket;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/bitbucket
    cp -r . $out/bitbucket
    runHook postInstall
  '';

  meta = {
    description = "Noctalia plugin: Bitbucket Cloud pull requests waiting on your review";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
