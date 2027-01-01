# encoding: utf-8
# frozen_string_literal: true

# Redmine plugin to preview various file types in redmine's preview pane
#
# Copyright © 2018 -2022 Stephan Wenzel <stephan.wenzel@drwpatent.de>
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License
# as published by the Free Software Foundation; either version 2
# of the License, or (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program; if not, write to the Free Software
# Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
#

module RedmineMorePreviews
  class Converter
     
    # Base class for Converters.
    # Converters are registered using the <tt>register</tt> class method that acts as the public constructor.
    #
    #   RedmineMorePreviews::Converter.register :textmate do
    #     name 'Example text to html converter'
    #     author 'John Smith'
    #     description 'This is an example converter for RedmineMorePreviews'
    #     version '0.0.1'
    #     settings :default => {'foo'=>'bar'}, :partial => 'settings/settings'
    #     class_name 'Textmate'
    #     mime_types(:txt => {:formats => [:html], :mime => 'text/plain'})
    #   end
    #
    # === Converter attributes
    #
    # +settings+ is an optional attribute that let the converter be configurable.
    # It must be a hash with the following keys:
    # * <tt>:default</tt>: default value for the plugin settings
    # Example:
    #   settings :default => {'foo'=>'bar'}
    #
    
    ######################################################################################
    # includes
    ######################################################################################
    include RedmineMorePreviews::Exceptions
    
    ######################################################################################
    # constants
    ######################################################################################
    FORMATS      = %i(html inline txt pdf png jpg gif xml)
    FORMAT_MIMES = {"html"  => "text/html",  "inline" => "text/html", 
                    "txt"   => "text/plain", "pdf"    => "application/pdf", 
                    "png"   => "image/png",  "jpg"    => "image/jpeg",
                    "gif"   => "image/gif",  "xml"    => "text/xml" }
    
    ######################################################################################
    # variables
    ######################################################################################
    cattr_accessor :directory
    self.directory = File.join(Redmine::Plugin.find(:redmine_more_previews).directory, "converters")
    
    # absolute path to the public directory where converter plugins assets are copied
    cattr_accessor :public_directory
    self.public_directory = File.join(Redmine::Plugin.public_directory, "redmine_more_previews", "converters")
    
    @registered_converters = {}
    @used_partials = {}
    
    ######################################################################################
    # fields
    ######################################################################################
    class << self
    
      attr_reader :registered_converters
      private :new
      
      def def_field(*names)
        class_eval do
          names.each do |name|
            define_method(name) do |*args|
              args.empty? ? instance_variable_get("@#{name}") : instance_variable_set("@#{name}", *args)
            end
          end
        end
      end #def
    end #class
    def_field(:name, :class_name, :threadsafe, :description, :directory, 
              :timeout, :shell_api, :url, :author, :author_url, :version,
              :conversion_timeout)
    attr_reader :id
    attr_accessor :mime_types, :converter_class, :semaphore, :path
    
    ######################################################################################
    # class methods
    ######################################################################################
    def self.register(id, **options, &block)
    
      return if registered_converters[id.to_sym] && !options[:force] == true # make registration idempotent
      
      c = new(id)
      c.instance_eval(&block)
      
      # Set a default name if it was not provided during registration
      c.name(id.to_s.humanize) if c.name.nil?
      # Set a default class if it was not provided during registration
      c.class_name(id.to_s.classify) if c.class_name.nil?
      # Set a default directory if it was not provided during registration
      c.directory(File.join(self.directory, id.to_s)) if c.directory.nil?
      # create a semaphore unless threadsafe
      c.threadsafe(false) if c.threadsafe.nil?
      # create a timeout value for shell execution
      c.timeout(5) if c.timeout.nil?
      # create a shell_api
      c.shell_api("open3") if c.shell_api.nil?
      
      unless File.directory?(c.directory)
        raise ConverterNotFound, "Converter not found. The directory for converter #{c.id} should be #{c.directory}."
      end
      
      c.path = RedmineMorePreviews::PluginLoader.directories.find {|d| d.to_s == c.directory}
      
      # Adds plugin locales if any
      # YAML translation files should be found under <plugin>/config/locales/
      Rails.application.config.i18n.load_path += Dir.glob(File.join(c.directory, 'config', 'locales', '*.yml'))
      
      # Prepends the app/views directory of the plugin to the view path
      view_path = File.join(c.directory, 'app', 'views')
      if File.directory?(view_path)
        ActionController::Base.prepend_view_path(view_path)
        ActionMailer::Base.prepend_view_path(view_path)
      end
      
      # Warn for potential settings[:partial] collisions
      if c.configurable?
        partial = c.settings[:partial]
        if @used_partials[partial]
          Rails.logger.warn "WARNING: converter settings partial '#{partial}' is declared in '#{c.id}' converter but it is already used by converter '#{@used_partials[partial]}'. Only one settings view will be used. You may want to contact those converter authors to fix this."
        end
        @used_partials[partial] = c.id
      end
      
      # create instance of the actual converter
      c.converter_class = c.class_name.constantize # rescue nil
      
      # create a semaphore even for threadsafe converters
      c.semaphore = Mutex.new
      
      # register mime type, unless already registered
      c.mime_types.each do |key, val|
        unless Mime::Type.lookup_by_extension(key.to_s)
          Mime::Type.register(val[:mime], key, val[:synonyms].to_a)
        end
      end if c.mime_types.is_a?(Hash)
      
      registered_converters[id] = c
    end #def
    
    # Returns an array of all registered converters
    def self.all
      registered_converters.values.sort
    end
    
    # Finds a converter by its id
    # Returns a ConverterNotFound exception if the converter doesn't exist
    def self.find(id)
      registered_converters[id.to_sym] || raise(ConverterNotFound)
    end
    
    # Clears the registered converters hash
    # It doesn't unload installed converters
    def self.clear
      @registered_converters = {}
    end
    
    # Removes a converter from the registered converters
    # It doesn't unload the converter
    def self.unregister(id)
      @registered_converters.delete(id)
    end
    
    # Checks if a converter is installed
    #
    # @param [String] id name of the converter
    def self.installed?(id)
      registered_converters[id.to_sym].present?
    end
    
    # Checks if converter is configurable
    #
    # Returns +true+ if the converter can be configured.
    def configurable?
      settings.is_a?(Hash) && settings[:partial].present?
    end
    
    # Loads the converters
    #
    #
    def self.load
      RedmineMorePreviews::PluginLoader.load
      plugin_assets_reloader = RedmineMorePreviews::PluginLoader.create_assets_reloader
      Rails.application.reloaders << plugin_assets_reloader
      unless Redmine::Configuration['mirror_plugins_assets_on_startup'] == false
        plugin_assets_reloader.execute
       end
    end
    
    ######################################################################################
    # convert methods
    ######################################################################################
    def self.convertible?( filename )
      ext = File.extname( filename ).gsub(/\A\./,"").downcase
      active_mime_types.key?(ext)
    end #def
    
    def self.cache_previews?
      ::Setting['plugin_redmine_more_previews']['cache_previews'].to_i > 0
    end #def
    
    def self.embed?
      ::Setting['plugin_redmine_more_previews']['embedding'].to_i == 0
    end #def
    
    def self.debug?
      ::Setting['plugin_redmine_more_previews']['debug'].to_i > 0
    end #def
    
    # limits of the conversions, see Constants::Defaults. A missing or non-positive
    # setting falls back to the default: the limits cannot be switched off
    def self.conversion_timeout
      positive_setting('conversion_timeout', Constants::Defaults::CONVERSION_TIMEOUT)
    end #def
    
    def self.lock_timeout
      positive_setting('lock_timeout', Constants::Defaults::LOCK_TIMEOUT)
    end #def
    
    def self.max_conversions
      positive_setting('max_conversions', Constants::Defaults::MAX_CONVERSIONS)
    end #def
    
    # bytes, see Constants::Defaults
    def self.max_repository_file
      positive_setting('max_repository_file', Constants::Defaults::MAX_REPOSITORY_FILE) * 1024 * 1024
    end #def
    
    def self.max_output
      positive_setting('max_output', Constants::Defaults::MAX_OUTPUT) * 1024 * 1024
    end #def
    
    def self.max_cache
      positive_setting('max_cache', Constants::Defaults::MAX_CACHE) * 1024 * 1024
    end #def
    
    # seconds, see Lib::RmpFailures
    def self.failure_ttl
      positive_setting('failure_ttl', Constants::Defaults::FAILURE_TTL) * 60
    end #def
    
    def self.positive_setting(key, default)
      value = ::Setting['plugin_redmine_more_previews'].to_h[key].to_i
      value > 0 ? value : default
    end #def
    private_class_method :positive_setting
    
    # options[:pathonly] skips content detection; options[:content] detects on
    # that string instead of reading filepath (repository entries are not on
    # disk: filepath is their name, and no file of that name is ever read,
    # also when the SCM gave no content)
    def self.mime( filepath, options={} )
    
      unless options[:pathonly]
      # try by file content
      source    = options.key?(:content) ? StringIO.new(options[:content].to_s) : Pathname.new(filepath)
      mime_type = Marcel::MimeType.for source, name: File.basename(filepath)
      if mime_type
        # several extensions of one type (f.i. tif and tiff), or of related types
        # (heic and heif, see :related): the settings of the file's own extension,
        # and none when that one is turned off. Under another name, the first
        # extension of the type itself
        ext     = extension_of(filepath)
        own     = active_mime_types[ext]
        mime    = (own if own && of_type?(own, mime_type)) ||
                  (active_mime_types.values.find{|opts| mime_type == opts["mime"] } unless turned_off?(ext, mime_type))
        return mime if mime
      end
      end
      
      # try by file extension
      ext       = extension_of(filepath)
      mime      = active_mime_types[ext] if ext.present?
      return mime if mime
      
      # give up
      raise ConverterNotFound
    end #def
    
    def self.extension_of( filepath )
      File.extname( filepath.downcase ).delete_prefix(".")
    end #def
    private_class_method :extension_of
    
    # whether the extension is one of the type (or a related type) of an active
    # converter, and is turned off there
    def self.turned_off?( ext, mime_type )
      # The last definition wins, just as when merging the tables.
      types = preview_mime_tables[:types].reverse_each.find { |h| h.key?(ext) }
      configured = types && types[ext]
      configured.present? && of_type?(configured, mime_type) && select_active(ext => configured).empty?
    end #def
    private_class_method :turned_off?
    
    # whether the settings of an extension are for the type, or a related one
    def self.of_type?( opts, mime_type )
      opts["mime"] == mime_type || Array(opts["related"]).include?(mime_type)
    end #def
    private_class_method :of_type?
    
    def self.conversion_mime( filepath, options={} )
      FORMAT_MIMES[mime( filepath, options )["format"]].presence || "application/octet-stream"
    end #def
    
    def self.conversion_ext( filepath, options={} )
      mime( filepath, options )["format"]
    end #def
    
    def self.responsible( file, options={} )
      find(mime( file, options )["converter"]) rescue nil
    end #def
    
    # how a file is converted: the settings of its type, with the converter
    # ("converter"), the output format ("format") and the media type ("mime"),
    # or an empty Hash when no active converter takes it. file and options as
    # for mime. The one decision the converter, the format, the name of the
    # cache directory and the URL of a preview are taken from (see
    # Attachment#preview_selection, Repository#preview_selection)
    def self.selection( file, options={} )
      mime( file, options )
    rescue ConverterNotFound
      {}
    end #def
    
    # options[:converter] names the converter already selected for the file
    # (see selection): it is not selected a second time. options[:source_content]
    # gives the content of a file that is not written yet (a repository entry, see
    # Repository#more_preview): the worker writes it when it converts, and serves
    # a stored preview without it. The worker is given the path of the file: the
    # file is opened only to fail as before when it cannot be read, and closed.
    # nil for a file that is gone
    def self.convert( file, storage_path, options={}, &block )
      content   = options[:source_content]
      # the file of an attachment is removed when its deletion is committed: a
      # conversion that found the attachment just before (see RmpLifecycle)
      # finds no file. No preview, as for a deleted attachment. Only a file
      # that is gone: one that cannot be looked at (File.exist? is false for
      # it as well) is an error, as before
      begin
        File.stat( file.to_s ) unless content
      rescue Errno::ENOENT
        return nil
      end
      converter = if options[:converter].present?
        find( options[:converter] ) rescue nil
      else
        responsible( file, content ? {:content => content.call.to_s} : {} )
      end
      worker    = converter&.worker(options.except(:converter).merge(:target => storage_path))
      raise ConverterNotFound unless worker
      begin
        File.open( file ) {} unless content
      rescue Errno::ENOENT
        # removed since it was looked for above
        return nil
      end
      worker.preview( file.to_s, &block )
    end #def
    
    ######################################################################################
    # view methods
    ######################################################################################
    def self.formats_for_select(formats=[])
      (FORMATS & Array(formats)).map{|f| [f.to_s,f.to_s]}
    end #def
    
    ######################################################################################
    # class methods: these deal only with settings, not with converter instances
    ######################################################################################
    def self.configured_converters
      begin 
        ::Setting['plugin_redmine_more_previews'].to_h rescue {}
      end["converter"].to_h
    end #def
    
    def self.active_converters
      select_active( configured_converters ).
      select{|key, val| installed?(key)}
    end #def
    
    # Scope the tables to one preview action, including its filters and views.
    # Outside it (settings, jobs, etc.) always read the current configuration.
    def self.with_preview_mime_types
      previous = Thread.current[:redmine_more_previews_mime_types]
      Thread.current[:redmine_more_previews_mime_types] = {}
      yield
    ensure
      Thread.current[:redmine_more_previews_mime_types] = previous
    end #def

    def self.preview_mime_tables
      tables = Thread.current[:redmine_more_previews_mime_types] || {}
      unless tables.key?(:active)
        types = mime_types_of(active_converters)
        # Select before merging: a disabled duplicate must not hide an active
        # extension. Keep disabled entries for the content fallback as well.
        tables[:types] = types
        tables[:active] = types.each_with_object({}) { |h, active| active.merge!(select_active(h)) }
      end
      tables
    end #def
    private_class_method :preview_mime_tables

    def self.active_mime_types
      preview_mime_tables[:active]
    end #def
    
    def self.mime_types_of( converters )
      converters.
        map do |id, converter|
          definitions = find(id).mime_types.to_h
          converter["mime_types"].to_h.map do |m,opts|
            definition = definitions[m.to_sym].to_h
            [m,opts.merge(
              "converter" => id, 
              "mime"      => definition[:mime],
              "synonyms"  => definition[:synonyms],
              "related"   => definition[:related],
              "icon"      => definition[:icon]
            )]
          end.to_h
        end.
        compact
    end #def
    
    def self.active_extensions
      extensions_of(active_mime_types)
    end #def
    
    def self.extensions_of( mime_types )
      mime_types.keys
    end #def
    
    def self.mime_doublette?(converter, mime_type)
      mime_types_of(active_converters.except(converter.id.to_s)).
        map{|h| select_active(h).keys }.
        flatten.
        include?(mime_type.to_s)
    end #def
    
    def self.select_active( h )
      h.select{|key,vals| [true, 1, "1"].include?(vals["active"]) }
    end #def
    
    ######################################################################################
    # instance methods
    ######################################################################################
    def initialize(id)
      @id = id.to_sym
      @mime_types = {}
    end
    
    def to_param
      id
    end
    
    def <=>(converter)
      self.id.to_s <=> converter.id.to_s
    end
    
    def settings(*args)
      if args.empty?
        @settings
      elsif args[0].is_a?(Hash)
        @settings = @settings.to_h.merge(args[0])
      end
    end #def
    
    def public_directory
      File.join(self.class.public_directory, id.to_s)
    end
    
    # Redmine may be mounted below a sub-URI (RAILS_RELATIVE_URL_ROOT), and the
    # plugin's assets are served from there as well; a converter emitting the
    # bare path would ask for a url that does not exist. The inline sanitizer
    # matches its stylesheet allow-list against the same root, see
    # Patches::ApplicationHelperPatch::InlinePreviewScrubber.
    #
    # The trailing slash is dropped exactly as Rails drops it when it builds a
    # url itself: "//plugin_assets/..." would be a protocol-relative url naming
    # a host, and would no longer match the allow-list either.
    def public_web_directory
      "#{Redmine::Utils.relative_url_root.to_s.chomp('/')}/plugin_assets/redmine_more_previews/converters/#{id.to_s}"
    end
    
    # Returns the absolute path to the plugin assets directory
    def assets_directory
      File.join(directory, 'assets')
    end
    
    ######################################################################################
    # field methods
    ######################################################################################
    def mime_types(*args)
      if args.empty?
        @mime_types
      else
        if args.first.is_a?(Hash)
          # :related are types (not registered with Rails, as :synonyms are) a file
          # of the extension may be detected as, f.i. image/heif for heic
          args.first.each{|mime, opts| opts.assert_valid_keys(:mime, :synonyms, :related, :formats, :icon, :active)}
          @mime_types.merge!(args.first).symbolize_keys!
        elsif %w(String Symbol).include? args.first.class.name
          if args[1].is_a?(Hash)
            args[1].assert_valid_keys(:name, :synonyms, :formats, :active ) 
            @mime_types.merge!(args.first.to_sym => args[1])
          end
        end
        @mime_types.each{|k,v| v[:active] = true unless v.key?(:active)}
      end
    end #def
    
    def worker_attributes
      [:name, :preview_format, :threadsafe, :semaphore, :timeout, :shell_api, :mime_types, :settings, :version].map{|k| [k, try(k)] }.to_h
    end #def
    
    def worker(options={})
      converter_class.new( id, worker_attributes.merge(options) )
    end #def
    
    def compare_versions(requirement, current)
      requirement = requirement.split('.').collect(&:to_i)
      requirement <=> current.slice(0, requirement.size)
    end
    private :compare_versions
    
    # Sets a requirement on a Redmine converter version
    # Raises a ConverterRequirementError exception if the requirement is not met
    #
    # Examples
    #   # Requires a converter named :foo version 0.7.3 or higher
    #   requires_redmine_converter :foo, :version_or_higher => '0.7.3'
    #   requires_redmine_converter :foo, '0.7.3'
    #
    #   # Requires a specific version of a Redmine converter
    #   requires_redmine_converter :foo, :version => '0.7.3'              # 0.7.3 only
    #   requires_redmine_converter :foo, :version => ['0.7.3', '0.8.0']   # 0.7.3 or 0.8.0
    def requires_redmine_converter(converter_name, arg)
      arg = { :version_or_higher => arg } unless arg.is_a?(Hash)
      arg.assert_valid_keys(:version, :version_or_higher)
      
      begin
        converter = Converter.find(converter_name)
      rescue ConverterNotFound
        raise ConverterRequirementError.new("#{id} converter requires the #{converter_name} converter")
      end
      current = converter.version.split('.').collect(&:to_i)
      
      arg.each do |k, v|
        v = [] << v unless v.is_a?(Array)
        versions = v.collect {|s| s.split('.').collect(&:to_i)}
        case k
        when :version_or_higher
          raise ArgumentError.new("wrong number of versions (#{versions.size} for 1)") unless versions.size == 1
          unless (current <=> versions.first) >= 0
            raise ConverterRequirementError.new("#{id} converter requires the #{converter_name} converter #{v} or higher but current is #{current.join('.')}")
          end
        when :version
          unless versions.include?(current.slice(0,3))
            raise ConverterRequirementError.new("#{id} converter requires one the following versions of #{converter_name}: #{v.join(', ')} but current is #{current.join('.')}")
          end
        end
      end
      true
    end #def
    
  end #class
end #module
