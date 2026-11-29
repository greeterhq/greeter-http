# frozen_string_literal: true

require 'rackup/handler/webrick'
Rackup::Handler::WEBrick::Input.class_eval { def rewind; end unless method_defined?(:rewind) }
