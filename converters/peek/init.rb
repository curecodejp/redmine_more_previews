# encoding: utf-8
#
# RedmineMorePreviews pdf previewer
#
# Copyright © 2020 Stephan Wenzel <stephan.wenzel@drwpatent.de>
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
# 1.0.0
#       - initial version
# 1.0.1
#       - required files for non eager loading
# 1.1.0
#       - added internationalization for de, en, es, fr, pt, ru, jp, zh
# 1.1.1
#       - fixed japanese localization
# 1.1.2
#       - validate PDF headers before thumbnail conversion
# 1.1.3
#       - convert PDF thumbnails with the plugin's time limit and ImageMagick resource limits
#
#
# 1.1.4
#       - Limit raster converter address space and reject partial output after a failed ImageMagick conversion.

require_relative 'lib/peek'

RedmineMorePreviews::Converter.register :peek do
  name           'Peek'
  author         'Stephan Wenzel'
  description    'Preview PDF in preview pane'
  version        '1.1.4'
  url            'https://github.com/HugoHasenbein/redmine_more_previews_peek'
  author_url     'https://github.com/HugoHasenbein/redmine_more_previews_peek'
                 
  settings       :logo    => "logo.png",
                 :partial => 'settings/redmine_more_previews/peek/settings'
                 
  mime_types     :pdf  =>    {:formats => [:pdf, :jpg, :png, :gif], :mime => "application/pdf" }
end

