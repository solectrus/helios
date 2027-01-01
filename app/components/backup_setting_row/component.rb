module BackupSettingRow
  # One entry in the row of backup settings on the Backups page: an icon tile, a
  # label with its current value below, and a chevron. The entries
  # share this markup and only differ in icon, label and value.
  class Component < ViewComponent::Base
    def initialize(path:, icon:, label:, value:, icon_class: 'bg-base-content/5 text-muted')
      super()
      @path = path
      @icon = icon
      @label = label
      @value = value
      @icon_class = icon_class
    end
  end
end
