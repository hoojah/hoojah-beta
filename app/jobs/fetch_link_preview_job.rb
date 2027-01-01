class FetchLinkPreviewJob < ApplicationJob
  discard_on ActiveJob::DeserializationError

  # The check is repeated here because several posts sharing a new link each enqueue one.
  def perform(link_preview)
    link_preview.fetch! if link_preview.needs_fetch?
  end
end
