# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# PDF rasterization must not spawn ImageMagick/Ghostscript without the process
# address-space budget. Passing the budget also covers their child processes.
class PeekMemoryTest < ActiveSupport::TestCase
  def setup
    @dir = Dir.mktmpdir('rmp-peek')
    @source = File.join(@dir, 'sample.pdf')
    File.binwrite(@source, "%PDF-1.4\n%%EOF\n")
    Redmine::Thumbnail.stubs(:gs_available?).returns(true)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_raster_preview_passes_memory_budget_to_process
    %w(jpg png gif).each do |format|
      worker = Peek.allocate
      worker.source = @source
      worker.preview_format = format
      worker.tmpdir = @dir
      worker.tmptarget = File.join(@dir, "index.#{format}")
      worker.expects(:command).with do |command, options|
        command.include?('pdf:') &&
          options == {memory: RedmineMorePreviews::Conversion::RASTER_PROCESS_MEMORY}
      end.returns(true)
      worker.convert
    end
  end

  def test_pdf_passthrough_does_not_spawn_a_converter
    worker = Peek.allocate
    worker.source = @source
    worker.preview_format = 'pdf'
    worker.tmptarget = File.join(@dir, 'copy.pdf')
    worker.expects(:command).never
    worker.convert
    assert_equal File.binread(@source), File.binread(worker.tmptarget)
  end
end
