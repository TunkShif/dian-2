module SpecFixtures
  ROOT = Path[__DIR__].join("../fixtures").expand

  def self.read(relative_path : String) : String
    File.read(ROOT.join(relative_path))
  end
end
