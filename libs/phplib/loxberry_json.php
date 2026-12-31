<?php

class LBJSON 
{ 
	public $VERSION = "2.0.2.2";
	public $DEBUG = 0;

	public $slave;
	private $filename;
	private $original;
	private $damaged = false;
	
	public function __get($key) {
		return is_object( $this->slave ) && property_exists( $this->slave, $key ) ? $this->slave->{$key} : null;
	}

	public function __isset($key) {
		return is_object( $this->slave ) && isset( $this->slave->{$key} );
	}

	public function __set($key, $value) {
		if( is_array( $this->slave ) ) {
			$this->slave[$key] = $value;
		} else {
			$this->slave->{$key} = $value;
		}
	}

	public function __unset($key) {
		if( is_object( $this->slave ) ) unset( $this->slave->{$key} );
	}

	public function __construct($filename)
	{
		
		$this->filename = $filename;
		$content = is_file($filename) ? file_get_contents($filename) : "";
		$slave = json_decode((string)$content);
		if( !is_object($slave) && !is_array($slave) ) {
			// A missing or empty file is a new file. The content of a damaged file is kept.
			$slave = new stdClass();
			if( $content === false || trim($content) !== "" ) {
				$this->damaged = true;
				error_log("loxberry_json: ERROR reading file $filename: " . ($content === false ? "not readable" : "no valid JSON"));
			}
		}
		$this->original = serialize($slave);
		$this->slave = $slave;
		
	}
	
	public function filename($filename = null) {
		if( !empty($filename) ) {
			$this->filename = $filename;
		}
		return $this->filename;
	}

	public function write() {
		
		// echo "Write file\n";
		if( serialize($this->slave) == $this->original ) {
			// echo "  Nothing changed.\n";
			return;
		} else {
			// echo "  Something changed.\n";
			if ($this->damaged) {
				error_log("loxberry_json: write: ERROR file could not be read, not overwriting " . $this->filename );
				return;
			}
			$jsonstr = json_encode($this->slave, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
			if ($jsonstr === false) {
				// Writing would leave an empty file
				error_log("loxberry_json: write: ERROR " . json_last_error_msg() . ", not writing file " . $this->filename );
				return;
			}
			// Open an existing file without creating it: file_put_contents would create it (O_CREAT),
			// and then the kernel (fs.protected_regular) refuses root a file of loxberry in /dev/shm or /tmp
			$fh = @fopen($this->filename, 'r+') ?: fopen($this->filename, 'c');
			$written = false;
			if ($fh !== false) {
				$written = flock($fh, LOCK_EX) && ftruncate($fh, 0) && fwrite($fh, $jsonstr) === strlen($jsonstr);
				fclose($fh);
			}
			if (!$written) {
				error_log("loxberry_json: write: ERROR writing file " . $this->filename );
				return;
			}
			$this->original = serialize($this->slave);
		}
	}
}
