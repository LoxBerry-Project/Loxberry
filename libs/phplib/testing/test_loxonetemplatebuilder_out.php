#!/usr/bin/env php
<?php

require_once "loxberry_loxonetemplatebuilder.php";

$vo = new VirtualOut( [ "Title" => "Test", "Address" => "http://192.168.0.11" ] );

echo "Title of VO: " . $vo->Title . "\n";

// Digital command
$linenr = $vo->VirtualOutCmd( [
	"Title" 	=> "Light",
	"CmdOn"		=> "/light?on&room=1",
	"CmdOff"	=> "/light?off&room=1"
] );

// Analog command
$linenr = $vo->VirtualOutCmd( [
	"Title" 		=> "Dimmer",
	"Analog"		=> true,
	"CmdOnMethod"	=> "post",
	"CmdOn"			=> "/dim",
	"CmdOnPost"		=> '{"value":<v>}'
] );

echo $vo->output();
